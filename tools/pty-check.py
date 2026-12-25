#!/usr/bin/env python3
"""Drive the real editor in a pty and check the things unit tests cannot see.

The unit suites never open a terminal and never redisplay, so a whole
class of bug is invisible to them:

  * a library moved without one of its imports - `editor/disp-table.sld`
    was moved with `(scheme base)' and `(scheme char)' but not
    `(scheme write)', so `display' was unbound. Every test passed and the
    editor died on its first redisplay.
  * a command run while a minibuffer is active acting on the wrong
    buffer, or an error the command loop swallows so that the prompt
    draws over the message and typed text leaks into the buffer.
  * a definition a library cannot export because the name is imported -
    `(define newline ...)' was dropped, and RET called Scheme's output
    procedure.  It clears the echo area as if a command had run, so only
    the file on disk shows it.

Both were found by hand, in a pty, after the suites were green. This
script is that check, kept.

Usage:  python3 tools/pty-check.py [name ...]
        (no arguments runs every check)

Each check starts `se` (the editor's entry point) on a real terminal, sends keys, and
asserts on the screen and on the files left behind. Exit status is 0 when
every check passes.
"""
import os, pty, re, select, shutil, signal, socket, subprocess, sys, time, base64, tempfile

# The editor loads `$XDG_CONFIG_HOME/schemacs/init.scm' as it starts
# (`startup.sld', GNU Emacs's `user-init-file' search). A developer's own
# init file is not part of what these checks test, and one that does
# anything at all changes what they see: the author's opens the REPL back
# door, which - because an open REPL shortens the editor's wait so the
# server gets a turn - changes how the editor waits for every key. Each
# editor here is given an empty config directory, so a run depends on the
# tree and on nothing else.
#
# The legacy `$HOME/.schemacs' is still reachable when a developer has
# one; there is no way to close that without moving HOME, which these
# checks do use.
TEST_CONFIG_HOME = tempfile.mkdtemp(prefix='schemacs-test-config-')

# The mode line, as the checks below find it. `mode-line-position`
# (`bindings.el:727`) draws the percentage word or `NN%` and then the
# line number - `Top L1`, `All L3`, ` 5% L20` - so a row with both is the
# mode line. It used to be found by the tree's old `-- L1 C0` spelling,
# which Emacs does not have and which the position construct replaced.
MODE_LINE_RE = re.compile(
    r"(?:Top|All|Bot|Bottom|[0-9]+%).*(?: L[0-9]+|\([0-9]+,[0-9]+\))")

def mode_line_has_line(row, n):
    """Whether the mode line ROW says point is on line N.

    `mode-line-position` draws the line as ` L<n>` when only Line Number
    mode is on, and as ` (n,col)` when Column Number mode is on too - the
    battery's init turns that on, so both shapes count.
    """
    return (" L%d" % n) in row or ("(%d," % n) in row

# **And it holds an init file that inhibits the startup screen.** The tree
# ships a `schemacs/splash.txt', so every editor started with a file
# argument shows the file above and the splash below
# (`schemacs/startup.scm') - which is what a user wants and what
# these checks are not about. `inhibit-startup-screen' is `startup.el''s
# variable and this tree keeps it in `startup.sld', so the init file
# imports that library to reach it, exactly as a user's would. Every check
# then loads an init file, which is worth having for its own sake. The
# checks that *are* about the splash pass their own `config=' with no init
# file in it.
NO_SPLASH_INIT = (
    '(import (schemacs startup))\n'
    '(import (schemacs frame))\n'
    '(import (schemacs menu-bar))\n'
    '(import (schemacs simple))\n'
    '(inhibit-startup-screen #t)\n'
    ';; **Column Number mode is on for these checks.** Emacs\'s default\n'
    ';; mode line shows only the line number (`mode-line-position`,\n'
    ';; `bindings.el:727`), and several checks below read the *column*\n'
    ';; off the mode line as their oracle for where point is. With this\n'
    ';; mode on the position reads ` (LINE,COL)`.\n'
    '(column-number-mode 1)\n'
    ';; The frame exists before the init file is read, so the mode has to\n'
    ';; be turned off on it as well as on the frames to come.\n'
    '(menu-bar-mode -1)\n'
    ';; **The menu bar is off for these checks.** A terminal frame draws\n'
    ';; one - `menu-bar-mode` is on by default - and the bar is the\n'
    ';; frame\'s first row, which is where a lot of what follows measures\n'
    ';; text from. Emacs\'s own tests turn it off the same way. The bar\n'
    ';; has its own check, `tty-menu`, which passes a config without this\n'
    ';; line. The default alist is set as well as the frame, because the\n'
    ';; checks that make extra frames would otherwise get a bar back.\n'
    "(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))\n"
    # **The cursor blink is off.** `blink-cursor-mode` is Emacs's default
    # and this tree blinks on a timer (`*blink-cursor-delay*` 0.5 s), so
    # a repaint of the cursor cell can land in any settle window and
    # restart it. No check is about blinking (the timer machinery has its
    # own unit tests), and turning it off makes "the editor went quiet"
    # mean the editor, not the clock. Measured: it did **not** explain the
    # 400 ms settle outliers - those were checks passing a large `gap`,
    # which is a pacing value and is not used any more - so this is a
    # de-jitter measure, not a fix.
    '(blink-cursor-mode -1)\n')
_CFG = os.path.join(TEST_CONFIG_HOME, 'schemacs')
os.makedirs(_CFG, exist_ok=True)
open(os.path.join(_CFG, 'init.scm'), 'w').write(NO_SPLASH_INIT)

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

C_x = b"\x18"
C_h = b"\x08"
RET = b"\r"
C_c = b"\x03"
C_f = b"\x06"
M_colon = b"\x1b:"
C_a = b"\x01"
C_k = b"\x0b"
C_s = b"\x13"
C_u = b"\x15"
C_g = b"\x07"
C_e = b"\x05"   # C-e, end-of-line
C_q = b"\x11"   # C-q, quoted-insert
C_r = b"\x12"   # C-r, recursive-edit / find-file-read-only's chord
C_v = b"\x16"   # C-v, scroll-up / find-alternate-file's chord
M_TILDE = b"\x1b~"   # M-~
# The arrow keys. A terminal in keypad application mode - which is what
# ncurses puts it in when the editor starts - sends these three bytes for
# `<down>' and `<up>', and the same with a leading ESC for `M-<down>' and
# `M-<up>'. (`ESC [ B' is the *normal* mode spelling, which is not what a
# terminal sends here and which ncurses does not recognise.)
DOWN = b"\x1bOB"
UP = b"\x1bOA"
M_DOWN = b"\x1b" + DOWN
M_UP = b"\x1b" + UP
RET = b"\r"
ESC = b"\x1b"
TAB = b"\t"


def resize(fd, pid, rows, cols):
    """Make the pty ROWS x COLS and tell the editor, as a terminal does.

    A real resize reaches the program two ways: the kernel's window size
    changes (which `lines' and `cols' read) and SIGWINCH is delivered
    (which ncurses turns into a KEY_RESIZE event). Both are sent here.
    """
    import fcntl, struct, signal, termios
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
    os.kill(pid, signal.SIGWINCH)


# How long the editor must be silent before a check is considered to have
# seen everything it is going to see, and the longest it will wait in all.
#
# The three quiet values are tunable for experiments - `PTY_QUIET' (the
# end-of-drive wait), `PTY_STARTUP_QUIET' (the startup wait) and
# `PTY_GAP' (the per-key pacing, below) - and the defaults here are what
# a run uses. Measured full battery on this 16-core machine, 219 drives:
# gap 0.3 -> 388 s of key pacing, gap 0.05 -> 250 s (the rest is the
# editor's own response per key); startup and end waits are the other
# 330 s at 0.4.
QUIET = float(os.environ.get("PTY_QUIET", "0.2"))
STARTUP_QUIET = float(os.environ.get("PTY_STARTUP_QUIET", "0.2"))
SETTLE_MAX = 20.0
# The longest a single key waits for the editor to finish with it, before
# the harness gives up and sends the next one anyway.
KEY_MAX = 10.0
# **A check may put a condition in its key list instead of guessing a
# delay** - see WAIT and EXITED below. When one of those times out, the
# harness says so *inside the screen text* the check prints on failure
# (`WAIT_TIMED_OUT`), because a check that waited for the wrong thing
# otherwise fails somewhere else entirely and reads as an editor bug.
WAIT_TIMED_OUT = "[[harness: gave up waiting for %r]]"

# **Where the battery's wall time goes**, when SCHEMACS_PTY_PROFILE=1:
# the startup wait per drive, the per-key pacing, the end quiet wait,
# and how many drives and key elements there were. Printed at exit by
# an atexit handler. It exists so that "make the battery faster" is
# aimed by measurement rather than by guessing which sleep is big.
PROFILE = os.environ.get("SCHEMACS_PTY_PROFILE") == "1"
PROFILE_T = {"drives": 0, "keys": 0, "startup": 0.0, "key_settle": 0.0,
             "end_wait": 0.0, "tail": 0.0, "first_key": 0.0, "rest_key": 0.0,
             "first_n": 0, "rest_n": 0}


def _profile_report():
    if PROFILE:
        t = PROFILE_T
        print("pty profile: %d drives, %d key elements; startup %.1fs, "
              "key pacing %.1fs, end waits %.1fs, kill tail %.1fs"
              % (t["drives"], t["keys"], t["startup"], t["key_settle"],
                 t["end_wait"], t["tail"]))
        # The per-key average hides its shape: the first element of a
        # drive waits behind the editor's own start, and the rest behind
        # the editor's response only. Two averages, so "slow keys" is a
        # measured statement rather than an average's guess.
        for cc, kk, dd, st in t.get("slow", [])[:12]:
            print("  slow key %s %r: %.0f ms  (first/last/reads: %s %s %.2f)"
                  % (cc, kk, 1000 * dd,
                     "%.0f" % (1000 * st[0]) if st and st[0] is not None
                     else "-",
                     "%.0f" % (1000 * st[1]) if st else "-",
                     st[2] if st else -1))
        if t.get("durs"):
            ds = sorted(t["durs"])
            n = len(ds)
            print("  per-key settle: min %.0f ms, median %.0f ms, p90 %.0f ms,"
                  " max %.0f ms over %d"
                  % (1000*ds[0], 1000*ds[n//2], 1000*ds[min(n-1, 9*n//10)],
                     1000*ds[-1], n))
        if t.get("resp_n"):
            print("  response to first byte: %.1fs over %d settled elements "
                  "(%.0f ms each); last byte at %.0f ms each over %.1f reads"
                  % (t["resp"], t["resp_n"],
                     1000 * t["resp"] / t["resp_n"],
                     1000 * t["last_delay"] / t["resp_n"],
                     t.get("reads", 0) / t["resp_n"]))
        if t["first_n"]:
            print("  first key of a drive: %.1fs over %d (%.0f ms each); "
                  "rest: %.1fs over %d (%.0f ms each)"
                  % (t["first_key"], t["first_n"],
                     1000 * t["first_key"] / t["first_n"],
                     t["rest_key"], t["rest_n"],
                     1000 * t["rest_key"] / max(1, t["rest_n"])))


if PROFILE:
    import atexit
    atexit.register(_profile_report)


def WAIT(text):
    """A key-list element: wait until TEXT has been drawn.

    The editor is ready for the next key when the thing that key is
    *about* is on the screen - not when it has gone quiet, and not after
    a fixed pause. `C-x C-f` followed by `C-a C-k` is the case that
    matters: send `C-a` before the prompt is up and it acts on the
    buffer, and the check then fails about a minibuffer that was never
    entered. Under load the pause has to be longer and under no load it
    is wasted time, which is the definition of a race.

    TEXT is a byte string, as the check spells the screen text it waits
    for. It is given up on after KEY_MAX seconds, which is as long as a
    single key is given anywhere else here.
    """
    return ("wait", text)


# A key-list element: wait until the editor process has exited. A check
# whose condition is "the editor quit" asks this rather than reading the
# silence after its last key - a `C-x C-c` on a modified buffer saves its
# file, goes quiet while the write lands, and exits only after that.
EXITED = ("exited",)



# The pacing default, overridable for experiments: `PTY_GAP=0.05` asks
# whether keys can be queued on each other safely (a human typing fast is
# the same situation), which is the difference between 388 s and ~20 s of
# per-key settling in a full battery.
DEFAULT_GAP = float(os.environ.get("PTY_GAP", "0.05"))


def drive(keys, path, settle=0.3, gap=None, term=None, background="0000/0000/0000",
          report_exit=False, during=None, config=None, colorterm=None,
          segments=None):
    """Run the editor on PATH, send KEYS, and return everything it drew.

    PATH of None starts the editor with **no file arguments**, which is
    what the startup screen is shown for.

    DURING, when given, is called once the editor is up and has gone quiet
    and *before* it is killed - for a check that has to talk to the editor
    while it is still running (the back door). Whatever the editor draws
    in response is drained too, so the screen that comes back includes it.

    CONFIG is the `XDG_CONFIG_HOME' the editor is given; the default is
    the empty one above, whose init file inhibits the startup screen. A
    check about the splash passes a directory with no init file in it.

    TERM is the terminal type the editor is told it has (default: the
    `xterm' of the 8-colour checks, or $SCHEMACS_TEST_TERM).  BACKGROUND
    is what this pretend terminal answers when asked its background
    colour, as `rgb:RRRR/GGGG/BBBB'; the default is black, which is what
    a dark terminal says.  `term/xterm.el' asks - `\\e[>0c' to learn who
    it is talking to, then `\\e]11;?' and `\\e]10;?' - and waits up to
    two seconds for each answer, so the harness answers as xterm would
    or the editor would spend six seconds starting.  None means answer
    nothing, which is what a pty with no terminal behind it does.

    With REPORT-EXIT true, the return is (SCREEN . EXITED-P): whether
    the editor had already quit on its own when the harness went to kill
    it - which a command like C-x C-c is supposed to make it do.

    **A key is bytes, or one of three conditions.** `("resize" ROWS COLS)`
    resizes the terminal; `WAIT (TEXT)` waits until TEXT has been drawn;
    `EXITED` waits until the process has exited. The last two exist so a
    check can say what it is waiting *for*: a check that waits for the
    thing it is about to assert on cannot race the editor, and one that
    waits for a quiet terminal can - which is what `save-y-n` did, and
    what `C-x C-f` then `C-a` did for four other checks.

    SEGMENTS, when a list, is filled with `(key, text)` pairs - the output
    each ordinary key produced, up to the next key. A check about what a
    *single* keystroke writes needs it: the whole transcript has the
    startup and every other key in it.
    """
    if gap is None:
        gap = DEFAULT_GAP
    pid, fd = pty.fork()
    if pid == 0:
        os.environ["GUILE_WARN_DEPRECATED"] = "no"
        os.environ["XDG_CONFIG_HOME"] = config or TEST_CONFIG_HOME
        os.environ["TERM"] = term or os.environ.get("SCHEMACS_TEST_TERM", "xterm")
        # **Pinned, not inherited.** `COLORTERM' is Emacs's cue for a
        # direct-colour terminal (`term.c:4755'), and a developer's own
        # shell may or may not set it - so a check would draw differently
        # on two machines. `colorterm="truecolor"' is how the check that
        # is *about* it asks for it.
        os.environ["COLORTERM"] = colorterm or ""
        os.chdir(REPO)
        # **`bin/se', which is the editor's one entry point.** This used to
        # run `main-ncurses.scm', a second launcher of its own that
        # duplicated what `se' + `schemacs/main.scm' do (the back door, the
        # command line, the port-file cleanup) - and did less: no `-w', no
        # `--chdir', no `-q', no usage. That script is gone, so this runs
        # the real thing. `bin/se''s shebang carries the same
        # `GUILE_WARN_DEPRECATED=no' and `--no-auto-compile' this passed to
        # guile directly, and it resolves the tree from its own file name
        # (`(current-filename)', one directory up) - so `-L' is no longer
        # needed either.
        #
        # It moved there on 2026-10-10 (`bin/' is where the Makefile
        # installs launchers from); this was `REPO/se' until then, and its
        # absence is what made the back-door check die with
        # "ConnectionRefusedError" rather than a check failure.
        se = os.path.join(REPO, "bin", "se")
        argv = [se] + ([path] if path is not None else [])
        os.execv(se, argv)
    out = b""
    answers = {
        # Secondary DA: an xterm of a version that reports its colours
        b"\x1b[>0c": b"\x1b[>41;370;0c",
        b"\x1b]11;?\x1b\\": b"\x1b]11;rgb:%s\x1b\\" % background.encode()
                        if background else None,
        b"\x1b]10;?\x1b\\": b"\x1b]10;rgb:ffff/ffff/ffff\x1b\\",
    }
    answered = set()

    def drain(timeout):
        # Read whatever is available within TIMEOUT, and answer how many
        # bytes arrived. The count is what lets the settle below wait for
        # the editor to go *quiet* instead of for a fixed time.
        got = 0
        while select.select([fd], [], [], timeout)[0]:
            try:
                d = os.read(fd, 65536)
            except OSError:
                break
            if not d:
                break
            out_extend(d)
            got += len(d)
        return got

    def wait_quiet(quiet_for, longest):
        # **Silence measured against the last byte, not counted in
        # windows.** The old loop asked `drain(0.05)` for a whole empty
        # window *and* the window that collected the response, so one
        # settled key-print cost ~105 ms whatever the editor did - and
        # the editor answers a key in 1-5 ms (measured). Here each
        # select waits only the time still missing before QUIET_FOR is
        # true, so the same rule - "no byte for QUIET_FOR" - costs
        # QUIET_FOR.
        last = time.time()
        t0 = last
        first = None
        seen = 0
        deadline = last + longest
        while True:
            now = time.time()
            quiet = now - last
            if quiet >= quiet_for or now >= deadline:
                if PROFILE:
                    PROFILE_T["_settle"] = (first - t0 if first is not None
                                            else None, last - t0, seen)
                if PROFILE and first is not None:
                    PROFILE_T["resp"] = PROFILE_T.get("resp", 0.0) + first - t0
                    PROFILE_T["resp_n"] = PROFILE_T.get("resp_n", 0) + 1
                    # time from the first byte to the last one, and how
                    # many reads carried them
                    PROFILE_T["last_delay"] = (PROFILE_T.get("last_delay", 0.0)
                                               + last - t0)
                    PROFILE_T["reads"] = PROFILE_T.get("reads", 0) + seen
                return
            slice_ = min(quiet_for - quiet, 0.02, deadline - now)
            if slice_ <= 0:
                return
            if select.select([fd], [], [], slice_)[0]:
                try:
                    d = os.read(fd, 65536)
                except OSError:
                    return
                if not d:
                    return
                if first is None:
                    first = time.time()
                out_extend(d)
                last = time.time()
                seen += 1

    def out_extend(d):
        # One place that appends to the transcript and answers the
        # terminal's queries, so `wait_quiet` and `drain` cannot drift.
        nonlocal out
        out += d
        for query, reply in answers.items():
            if query in out and query not in answered:
                answered.add(query)
                if reply is not None:
                    os.write(fd, reply)


    # **The editor is ready when it has drawn and gone quiet, not when a
    # fixed time has run out.** SETTLE stays as a *floor* - 0.3 s, not
    # the old 1.5 - and what actually ends the wait is a screen drawn and
    # QUIET seconds of silence, the same rule the waits below use. The
    # 1.5 was the pre-quiet guess at "libraries loaded"; with the
    # draw-and-quiet criterion in place it only *added* a second of dead
    # time to every one of the ~200 drive() calls in the battery. A check
    # that needs longer can still pass `settle=`.
    #
    # It matters because a key sent before ncurses has put the terminal
    # into raw mode is eaten by the line discipline, silently: `C-u' is
    # `kill-line' there, `C-c' is SIGINT, `C-q' is `start'. Measured on a
    # machine at load average 4 (a loaded desktop is enough): the same
    # tree and the same checks gave **22/62**, with `C-u 5 a` saving
    # `5ahello` - the C-u gone without a trace - and 62/62 when the
    # machine was quiet. A fixed 1.5 s was a guess at the library load,
    # and it is a guess that gets worse exactly when the machine is busy.
    profile_t0 = time.time()
    floor = time.time() + settle
    deadline = time.time() + SETTLE_MAX
    while time.time() < floor and time.time() < deadline:
        drain(0.02)
    while not out and time.time() < deadline:
        drain(0.02)
    # **Ready is a drawn screen, not a byte.** ncurses writes its
    # initialisation - the alternate screen, the clear - before the editor
    # has loaded the user environment and reached its command loop;
    # measured with a compiled tree, that burst is at 0.25 s and the first
    # full screen at 0.48 s (four of the five bytes are terminal queries,
    # which `out_extend` answers). "Any byte and then quiet" therefore
    # ended *inside* the startup whenever the gap was longer than
    # STARTUP_QUIET, and a key sent then was read by the command loop's
    # first iteration instead of by the command the check was driving. A
    # C-g sent in that window is not a key at all - its SIGINT records a
    # quit, and the loop's own `maybe-quit` answers it as "Quit": that is
    # the `quoted-insert` failure, "C-q C-g did not insert ^G ... Quit",
    # which came and went with the load. The mode line is what every
    # screen the editor draws has.
    while time.time() < deadline:
        if MODE_LINE_RE.search(screen_of(out.decode("utf-8", "replace"))):
            break
        drain(0.02)
    wait_quiet(STARTUP_QUIET, max(0.0, deadline - time.time()))
    if PROFILE:
        PROFILE_T["startup"] += time.time() - profile_t0
        PROFILE_T["drives"] += 1
        PROFILE_T["_sent"] = False

    # **A key is sent only once the editor has finished with the last
    # one.** The gap was a fixed sleep, which is a guess at how long a
    # command takes: a machine busier than the guess sends `C-a' before
    # the prompt a `C-x C-r' put up has been drawn, and `C-a' then acts on
    # the buffer instead of the prompt. That is a race, and it is why a
    # check could pass on its own and fail inside a full run.
    #
    # Quiet for GAP means the editor has drawn everything this key
    # produced. GAP is still the floor, so a key the editor answers with
    # nothing still gets the pause it always had.
    def settle(quiet_for, longest):
        wait_quiet(quiet_for, longest)

    def wait_until(criterion, longest):
        # Drain (which also answers the terminal's questions) until the
        # criterion holds or LONGEST runs out. Answers whether it held.
        deadline = time.time() + longest
        while time.time() < deadline:
            drain(0.05)
            if criterion():
                return True
        return False

    def process_has_exited():
        # Reap if it is gone, and *remember* it: the check's answer comes
        # from `exited' at the end, and a process reaped here must not be
        # looked for again.
        nonlocal exited_early
        done, _ = os.waitpid(pid, os.WNOHANG)
        if done == pid:
            exited_early = True
            return True
        return False

    exited_early = False

    # **The last ordinary key is not settled per key.** Its settle is
    # `settle(gap, ...)` - a wait for the same quiet the end-of-drive loop
    # below waits for, over the same bytes - so paying both charged every
    # check 0.3 s for nothing. The conditions (WAIT/EXITED) are not keys
    # and are handled in order regardless.
    marks = []
    last_key = -1
    for i, k in enumerate(keys):
        if not isinstance(k, tuple):
            last_key = i

    for i, k in enumerate(keys):
        if isinstance(k, tuple):
            if k[0] == "wait":
                # **the test of the condition, not a pause**: drain until
                # TEXT has been drawn, and say so in the screen text if it
                # never is - `out` is what the check reads. A partial
                # redraw writes only the glyphs that changed, so the prompt
                # or message TEXT may be on the screen without appearing
                # contiguously in the raw byte stream; match the
                # reconstructed screen too.
                def text_on_screen():
                    if k[1] in out:
                        return True
                    try:
                        return (k[1].decode("utf-8", "replace")
                                in screen_of(out.decode("utf-8", "replace")))
                    except Exception:
                        return False
                if not wait_until(text_on_screen, KEY_MAX):
                    out += (WAIT_TIMED_OUT % (k[1],)).encode()
                continue
            if k[0] == "exited":
                exited_early = wait_until(process_has_exited, KEY_MAX)
                continue
            if k[0] == "sleep":
                # **A pause that does not drain.** `nowait` writes are
                # issued back to back, which is one burst; this leaves the
                # editor part-way through one, which is where a C-g sent
                # behind it lands mid-queue. See `check_quit_during_burst`.
                time.sleep(k[1])
                continue
            if k[0] == "nowait":
                # **Bytes written and *not* waited for.** Every other key
                # is followed by a settle, which lets the editor catch up;
                # this one is for a burst that must still be queued when
                # the next write arrives - what holding a key down looks
                # like. See `check_quit_during_burst`.
                try:
                    os.write(fd, k[1])
                except OSError:
                    break
                continue
            # ("resize" rows cols): make the terminal that size, as a
            # window manager does, and let the editor notice
            resize(fd, pid, k[1], k[2])
            _t = time.time()
            settle(gap, KEY_MAX)
            if PROFILE:
                PROFILE_T["key_settle"] += time.time() - _t
                PROFILE_T["keys"] += 1
            continue
        if segments is not None:
            marks.append([k, len(out)])
        try:
            os.write(fd, k)
        except OSError:
            # The editor is gone (a crash the check is about). The keys
            # after this one have nowhere to go; the assertions will say
            # what happened from the screen collected so far.
            break
        if i != last_key:
            _t = time.time()
            settle(gap, KEY_MAX)
            if PROFILE:
                dt = time.time() - _t
                PROFILE_T["key_settle"] += dt
                PROFILE_T["keys"] += 1
                PROFILE_T.setdefault("durs", []).append(dt)
                if dt > 0.2:
                    PROFILE_T.setdefault("slow", []).append(
                        (PROFILE_T.get("check", "?"), k[:10], dt,
                         PROFILE_T.get("_settle")))
                if not PROFILE_T.get("_sent"):
                    PROFILE_T["first_key"] += dt
                    PROFILE_T["first_n"] += 1
                else:
                    PROFILE_T["rest_key"] += dt
                    PROFILE_T["rest_n"] += 1
        PROFILE_T["_sent"] = True
    # **Wait for the editor to go quiet, not for a fixed time.** The keys
    # have been sent; what the check is about to assert on is whatever
    # the editor drew in response. Sleeping a fixed 0.6 s and reading
    # whatever happened to arrive made every check a race with the
    # editor's redisplay: it passed or failed according to how fast the
    # machine got through the commands, which is why a loaded machine
    # failed a scattered and *different* set of checks each run.
    #
    # Quiet for QUIET seconds means the editor has finished - a redisplay
    # is one burst of output, so no output for a while is the end of it -
    # and the deadline is the backstop for a check that expects something
    # to arrive later.
    _t = time.time()
    wait_quiet(QUIET, SETTLE_MAX)
    if PROFILE:
        PROFILE_T["end_wait"] += time.time() - _t
    if during is not None:
        during()
        # and let whatever it made the editor draw arrive
        wait_quiet(QUIET, SETTLE_MAX)
    # If the editor quit on its own - a command like C-x C-c, or a file
    # it could not open - the wait below reaps it; otherwise it is still
    # running and gets killed. The distinction is what REPORT-EXIT asks
    # for: a quit command that leaves the editor alive reads as a
    # command that did nothing.
    if exited_early:
        exited = True
    else:
        done, _ = os.waitpid(pid, os.WNOHANG)
        exited = done == pid
    if not exited:
        try:
            os.kill(pid, 9)
        except Exception:
            pass
        os.waitpid(pid, 0)
    text = out.decode("utf-8", "replace")
    if segments is not None:
        for j, (key, start) in enumerate(marks):
            end = marks[j + 1][1] if j + 1 < len(marks) else len(out)
            segments.append((key, out[start:end].decode("utf-8", "replace")))
    return (text, exited) if report_exit else text


def check_minibuffer():
    """C-x C-f, then edit the prompt (C-a, C-k), type a path, RET.

    Fails if a command run with a minibuffer active acts on the frame's
    buffer instead of the prompt - which shows up as typed text leaking
    into the buffer, or as the file not being visited at all.
    """
    target = "/tmp/pty-check-target.txt"
    other = "/tmp/pty-check-other.txt"
    open(target, "w").write("TARGET-ONE\nTARGET-TWO\n")
    open(other, "w").write("other\n")

    screen = drive([C_x + C_f, WAIT(b"Find file: "), C_a, C_k,
                    target.encode(), RET, C_x + C_c, EXITED],
                   other)
    problems = []
    for want in ("TARGET-ONE", "pty-check-target.txt"):
        if want not in screen:
            problems.append("not on screen: %r" % want)
    if open(other).read() != "other\n":
        problems.append("the minibuffer's keys reached the buffer")
    return problems


def check_minibuffer_cx_o():
    """One C-x o leaves the prompt; the next key edits the buffer.

    GNU Emacs's `read_minibuf' selects the minibuffer window
    (`minibuf.c:840`), so `C-x o' steps *out* of the prompt and the next
    character goes to the buffer behind it. This tree set the prompt's
    buffer in that window and never selected it, so the asking window
    stayed selected and `C-x o' stepped *on* to the minibuffer: leaving
    took two presses, and a key typed after the first one went into the
    prompt. The file on disk is the assertion that cannot be faked -
    typing into the prompt leaves it untouched.
    """
    path = "/tmp/pty-check-cxo.txt"
    open(path, "w").write("hello\n")
    screen = drive([C_x + C_f, C_x + b"o", b"Z", C_x + C_s], path)
    problems = []
    got = open(path).read()
    if got != "Zhello\n":
        problems.append("after one C-x o the typed Z did not reach the "
                        "buffer (file %r, screen %r)" % (got, screen[:300]))
    if "Find file: " not in screen:
        problems.append("the prompt went away: %r" % (screen[-300:],))
    return problems


def check_minibuffer_arrows():
    """<up> in a prompt recalls the previous name; <down> comes back.

    `bindings.el:1284` and `:1288` bind the minibuffer's arrows to
    `next-line-or-history-element' and `previous-line-or-history-element',
    and this editor binds the same. `<down>' used to reach the *global*
    `next-line' - which, before the minibuffer window was selected, took
    the window's lines from the body buffer and point's offset from the
    prompt and died in `vector-ref'.
    """
    path = "/tmp/pty-check-arrows.txt"
    open(path, "w").write("arrows\n")
    # **Application-mode arrows**: the bytes a real xterm sends once
    # ncurses has put it in keypad mode (`\eOA`, `\eOB`), which is what
    # `keypad!' does. The `\e[A` spelling is the *normal*-mode one, and
    # a terminal only sends it when it has not been switched, so it is
    # not what this editor ever sees.
    UP = b"\x1bOA"
    DOWN = b"\x1bOB"
    prompt_with = "Find file: " + path
    problems = []
    # `C-a C-k` clears the directory the prompt is prefilled with, as the
    # `minibuffer` check does: the prefill is real text, and typing after
    # it would make the history entry the doubled name.
    typed = [C_x + C_f, C_a, C_k, path.encode(), RET]
    screen = screen_of(drive(typed + [C_x + C_f, UP], path))
    if prompt_with not in screen:
        problems.append("<up> did not recall the previous name "
                        "(screen %r)" % (screen[-400:],))
    screen = screen_of(drive(typed + [C_x + C_f, UP, DOWN], path))
    if prompt_with in screen:
        problems.append("<down> did not come back from the history entry "
                        "(screen %r)" % (screen[-400:],))
    return problems


def check_minibuffer_grows():
    """A prompt longer than the frame is wide is given the rows it wraps to.

    GNU Emacs resizes the minibuffer window for the *active* prompt -
    `redisplay_window`'s `resize_mini_window (w, false)` when
    `minibuf_level >= 1` (`xdisp.c:20575`), and `redisplay_internal`'s
    when the minibuffer window is selected (`:17575`) - so a prompt that
    wraps shows every row of itself. The port resized only for the echo
    area, and a 200-character `M-x` prompt showed only its last row.

    The screen is read as rows: with the window grown, at least two rows
    hold a long run of the typed character; in a one-row window only the
    row the window start chose has it. The prompt is left up - `drive'
    kills the editor after its settle - because a C-g would repaint the
    screen with "Quit" and the prompt's rows would be gone from the
    transcript's last full repaint.
    """
    path = "/tmp/pty-check-mini-grow.txt"
    open(path, "w").write("mini\n")
    M_x = b"\x1b" + b"x"
    screen = screen_of(drive([M_x, WAIT(b"M-x"), b"x" * 200], path))
    long_rows = sum(1 for row in screen.splitlines() if "x" * 60 in row)
    if long_rows < 2:
        return ["a 200-character prompt did not grow the minibuffer window "
                "(%d rows carry it; screen %r)" % (long_rows, screen[-400:])]
    return []


def check_truecolor():
    """A truecolor terminal is drawn in the theme's exact colours.

    GNU Emacs takes a colour by its 24-bit value when the terminal says
    it can take one (`term.c:4755`: the `setf24`/`setrgbf` string
    capabilities, the `RGB`/`Tc` flags, or `COLORTERM=truecolor`), and
    `(display-color-cells)` is then 16777216. Without it a theme's
    `:background "#142620"` goes through the 256-colour palette and comes
    out as `#005f00` - a hard green where Emacs shows a near-black nobody
    can see. ncurses cannot carry a 24-bit pair (`init-pair!` refuses
    one, measured), so each exact colour is defined into a palette slot
    with `init-color!`, which ncurses sends as OSC 4.

    The probe is a theme of its own so the colour is this check's:
    `#123456` must reach the terminal as `rgb:12/34/56` - and on the
    same terminal with `COLORTERM` empty it must not, which is what the
    editor drew before this existed.
    """
    themes = tempfile.mkdtemp(prefix="pty-check-themes-")
    open(os.path.join(themes, "truecolor-probe-theme.scm"), "w").write(
        '(define-theme truecolor-probe "A colour no 256-palette has.")\n'
        '(custom-theme-set-faces\n'
        " 'truecolor-probe\n"
        '  \'(default ((#t (:background "#123456" :foreground "#fedcba")))))\n'
        "(provide-theme 'truecolor-probe)\n")
    config = tempfile.mkdtemp(prefix="pty-check-truecolor-")
    os.makedirs(os.path.join(config, "schemacs"))
    open(os.path.join(config, "schemacs", "init.scm"), "w").write(
        NO_SPLASH_INIT
        + "(import (schemacs theme))\n"
        + '(*custom-theme-load-path* (cons "%s" (*custom-theme-load-path*)))\n' % themes
        + "(load-theme 'truecolor-probe #t)\n")
    path = "/tmp/pty-check-truecolor.txt"
    open(path, "w").write("truecolor\n")
    keys = [C_x + C_f, C_a, C_k, path.encode(), RET]
    problems = []
    screen = drive(keys, path, config=config, term="xterm-256color",
                  colorterm="truecolor")
    # **`ESC[48;2;R;G;Bm`, which is what `term.c` sends.** The old
    # expectation was OSC 4 - ncurses defining each exact colour into a
    # palette slot - and that workaround existed only because ncurses
    # cannot carry a 24-bit pair in `init_pair!`. The backend owns the
    # output now, so it writes the sequence `turn_on_face` writes:
    # `#123456` is R 18, G 52, B 86.
    if "\x1b[48;2;18;52;86m" not in screen:
        problems.append("the exact background never reached the terminal "
                        "(no `ESC[48;2;18;52;86m'; screen %r)"
                        % (screen[-400:],))
    screen = drive(keys, path, config=config, term="xterm-256color",
                  colorterm="")
    if "\x1b[48;2;18;52;86m" in screen:
        problems.append("a terminal that did not claim 24-bit colour was "
                        "sent one anyway")
    return problems


def check_save():
    """Type, save with C-x C-s, and check the file on disk.

    This is the path that runs the line-break encoder and the final-newline
    rule, neither of which the unit suites exercise through a real save.
    """
    path = "/tmp/pty-check-save.txt"
    open(path, "w").write("hello\n")
    drive([C_u, b"5", b"a", C_x + C_s, C_x + C_c], path)
    got = open(path).read()
    return [] if got == "aaaaahello\n" else ["saved %r, expected 'aaaaahello\\n'" % got]


def check_save_y_n():
    """The "Save file? " prompt answers on the key, with no RET.

    GNU Emacs's `map-y-or-n-p' reads a single key (`read-char-from-
    minibuffer'), so `y' or `n' alone answers "Save file X? " - it used
    to need a RET after the answer.  A bare `y' saves and (nothing else
    being modified) the exit proceeds; a bare `n' goes straight on to
    the "Modified buffers exist; exit anyway? " question.
    """
    path = "/tmp/pty-check-save-yn.txt"
    problems = []

    open(path, "w").write("hello\n")
    # `C-x C-c' asks, and `y' answers: the answer is given once the
    # question is on the screen, and the exit is *waited for* rather than
    # inferred from silence.
    screen, exited = drive([b"X", C_x + C_c, WAIT(b"Save file"), b"y", EXITED],
                           path, report_exit=True)
    # The prompt is `map-y-or-n-p`'s, so it is Emacs 31.1's - the option
    # list included. Measured on Emacs with the same command:
    #
    #   Save file /tmp/x.txt? (y, n, !, ., q, M-~, C-r, C-f, d or C-h)
    #
    # Ours has no `d` (diff needs subprocesses), which is the only
    # difference this check allows.
    if "(`y'" in screen or "(y, n, !, ., q" not in screen:
        problems.append("the save prompt is not map-y-or-n-p's: %r"
                        % [l for l in screen.split("\n") if "Save file" in l][-1:])
    if not exited or open(path).read() != "Xhello\n":
        problems.append("a bare `y' did not save the buffer and quit "
                        "(exited=%s file=%r)" % (exited, open(path).read()))

    open(path, "w").write("hello\n")
    # **Each answer waits for the question it answers.** That is what the
    # check is about - "the prompt answers on the key" - and it is what
    # makes the check independent of how fast the machine is: `n` typed
    # before "Save file? " is up would go to the buffer.
    screen, exited = drive([b"X", C_x + C_c, WAIT(b"Save file"), b"n",
                            WAIT(b"exit anyway"), b"no" + b"\r"], path,
                           report_exit=True)
    if exited:
        problems.append("a bare `n' should decline the save and ask "
                        "whether to exit anyway, not quit")
    if "exit anyway" not in screen:
        problems.append("after `n' the exit-anyway question did not "
                        "come up")
    # ...and it is `yes-or-no-p`'s own prompt, not just the words: the
    # question appears without another keypress (the WAIT above) and
    # asks for the whole word.
    if "exit anyway? (yes or no)" not in screen:
        problems.append("the exit-anyway question is not `yes-or-no-p`'s: %r"
                        % [l for l in screen.split("\n")
                           if "exit anyway" in l][-1:])
    if open(path).read() != "hello\n":
        problems.append("`n' was taken as a save (file %r)"
                        % open(path).read())
    return problems


def check_redisplay():
    """Just open a file and confirm it is drawn.

    The narrowest possible check, and the one that catches a missing
    import in the rendering path: a library that fails to compile at run
    time kills the editor before it draws anything.
    """
    path = "/tmp/pty-check-draw.txt"
    open(path, "w").write("VISIBLE-LINE\n")
    screen = drive([C_x + C_c], path)
    problems = []
    if "VISIBLE-LINE" not in screen:
        return ["the buffer was never drawn (a run-time error before "
                "redisplay?)"]
    # **The mode line's buffer name is `mode-line-buffer-id`, which is
    # `:weight bold`** (`bindings.el`'s
    # `propertized-buffer-identification`, faces.el's defface). The line
    # used to be joined with `string-append`, which drops text
    # properties, so the name was drawn like the rest of it.
    import re as _re
    i = screen.rfind("pty-check-draw.txt")
    before = screen[max(0, i - 60):i]
    sgr = _re.findall(r"\x1b\[([0-9;]*)m", before)
    bold = bool(sgr) and "1" in sgr[-1].split(";")
    if not bold:
        problems.append("the mode line's buffer name is not drawn bold: %r"
                        % screen[max(0, i - 60):i + 25])
    return problems


def check_newline():
    """Type two lines and RET, then quit without saving; save and re-read.

    RET is the check that `newline' is the editing command and not
    Scheme's output procedure.  When `(define newline ...)' in a library
    is dropped because `(scheme base)' also exports `newline', the keymap
    binds the output procedure: RET then writes a newline to standard
    output, inserts nothing, and clears the echo area as though a command
    had run.  Every unit test stays green through that.
    """
    path = "/tmp/pty-check-newline.txt"
    open(path, "w").write("")
    drive([b"a", RET, b"b", C_x + C_s, C_x + C_c], path)
    got = open(path).read()
    return [] if got == "a\nb\n" else [
        "RET did not insert a line break: file is %r, expected 'a\\nb\\n'" % got]


def check_crlf():
    """Save a CRLF file back as CRLF, over the startup path.

    The line-break convention a file was read with is the *buffer's* - GNU
    Emacs's `buffer-file-coding-system' - and saving encodes the breaks
    back with it.  It was a slot on the frame once, which meant one
    frame-wide answer for every buffer in it: visit a CRLF file and then
    an LF one, and saving the CRLF file rewrote it with LF.

    This drives the path the unit tests cannot: `se' visits
    the file named on the command line, which is where the convention is
    recorded now.
    """
    path = "/tmp/pty-check-crlf.txt"
    with open(path, "wb") as port:
        port.write(b"one\r\ntwo\r\n")
    drive([b"X", C_x + C_s, C_x + C_c], path)
    with open(path, "rb") as port:
        got = port.read()
    return [] if got == b"Xone\r\ntwo\r\n" else [
        "saved %r, expected b'Xone\\r\\ntwo\\r\\n' - the file's CRLF "
        "convention was not kept" % got]


def check_margins():
    """Display margins are drawn: the text area narrows to the sides.

    GNU Emacs's `(margin SIDE STRING)' display spec replaces its carrier
    character and draws STRING in that margin area (`xdisp.c:6378',
    `display_prop_string_p' `:6728'), and `set-window-margins' takes the
    two widths out of the text area.  On an 80-column terminal with 3 and
    3, `abcdef' with `b' carrying a right-margin "XYZ" draws
    `   acdef ... XYZ' - measured in `emacs -nw' on 31.1.

    The setup is an init file, because a terminal has no way to typeset a
    text property: `find-file-hook' runs with the file's buffer current
    and its window selected.
    """
    path = "/tmp/pty-check-margins.txt"
    open(path, "w").write("abcdef\n")
    import tempfile
    home = tempfile.mkdtemp(prefix="pty-margins-")
    cfg = os.path.join(home, "schemacs")
    os.makedirs(cfg)
    open(os.path.join(cfg, "init.scm"), "w").write(
        '(inhibit-startup-screen #t)\n'
        '(add-hook *find-file-hook*\n'
        '  (lambda ()\n'
        '    ;; The buffer\'s own widths: `switch-to-buffer\' runs\n'
        '    ;; `set-window-buffer!\' after this hook, and that takes the\n'
        '    ;; margins from them (`window.c:4411`).\n'
        '    (set-buffer-local-value! (current-buffer) \'left-margin-width 3)\n'
        '    (set-buffer-local-value! (current-buffer) \'right-margin-width 3)\n'
        '    (add-text-properties 2 3\n'
        '      (list \'display\n'
        '            (list (list \'margin \'right-margin) "XYZ")))))\n')
    out = drive([], path, config=home, settle=2.5)
    screen = screen_of(out)
    problems = []
    if "   acdef" not in screen:
        problems.append("the text did not start after a 3-column left "
                        "margin: screen %r" % screen)
    if "XYZ" not in screen:
        problems.append("the (margin right-margin \"XYZ\") string was not "
                        "drawn: screen %r" % screen)
    if "abcdef" in screen:
        problems.append("the display spec's carrier was still drawn: "
                        "screen %r" % screen)
    return problems


def check_cursor_once():
    """A keystroke that only moves the cursor hides and shows it once.

    The terminal has one cursor, so every write during a redisplay must
    hide it first (`tty_update_begin`) and show it after (`tty_update_end`)
    - but a redisplay that writes *nothing* must do neither, or the cursor
    blinks on a key that changed nothing. Two things broke that here: the
    command loop redisplays after the command and `read_char` redisplays
    again before it waits, and the menu bar's row was rewritten on every
    pass. The user saw it as the cursor flashing on every arrow key.

    The test is the output of one plain C-f: exactly one hide sequence,
    and not the menu bar's text (`File Edit ...`), which must only be
    redrawn when the bar was recomputed.
    """
    path = "/tmp/pty-check-cursor.txt"
    open(path, "w").write("alpha beta gamma delta\nsecond line\n")
    # **The menu bar is ON for this check**, unlike the rest of the
    # battery: its row is the one the redisplay used to rewrite on every
    # pass, and that rewrite is half of what made the cursor flash.
    import tempfile
    home = tempfile.mkdtemp(prefix="pty-cursor-")
    cfg = os.path.join(home, "schemacs")
    os.makedirs(cfg)
    open(os.path.join(cfg, "init.scm"), "w").write(
        '(import (schemacs startup))\n'
        '(inhibit-startup-screen #t)\n')
    # A first start warms the user's auto-compile cache: this check reads
    # one key's bytes, and a compile note arriving in that key's segment
    # would be measured as the key's output.
    drive([], path, settle=1.0, config=home)
    segs = []
    drive([C_f, C_f], path, settle=2.5, segments=segs, config=home)
    problems = []
    if len(segs) < 2:
        return ["the harness recorded %d key segments, not 2" % len(segs)]
    text = segs[-1][1]
    hides = text.count("\x1b[?25l")
    if hides == 0:
        problems.append("C-f wrote nothing at all - the cursor did not move "
                        "(a vacuous pass): %r" % text)
    elif hides > 1:
        problems.append("C-f hid the cursor %d times; one redisplay wrote "
                        "twice (menu bar or a second pass): %r"
                        % (hides, text))
    if "File Edit" in text or "File \x1b" in text:
        problems.append("C-f rewrote the menu bar: %r" % text)
    if len(text) > 200:
        problems.append("C-f wrote %d bytes for one cursor move - a whole "
                        "row is being redrawn: %r" % (len(text), text[:200]))
    return problems


def check_region_highlight():
    """The active region is drawn with Emacs's `region' face - visibly.

    Two terminals, two branches of the spec.  An 8-colour xterm takes
    the `(min-colors 8)' branch, white on blue.  A 256-colour xterm that
    reports a dark background takes `(background dark)': `blue3' with no
    foreground - the text keeps the terminal's own foreground, and the
    background is colour 20, the nearest of xterm's 256 to blue3.  That
    second case is the one that came out black on black: with no
    foreground the pair was made with -1, which ncurses refuses until
    `use-default-colors' has been called.
    """
    path = "/tmp/pty-check-region.txt"
    with open(path, "w") as port:
        port.write("visible-region-text\n")
    keys = [C_a, b"\x00", C_f, C_f, C_f, C_f, C_f]
    problems = []
    # A partial redraw writes only the changed glyph, so when the region
    # grows by one character each C-f the face run is one glyph, not the
    # whole word (`update_text_area` resyncs after the changed cell).
    # Accept either a whole-word run or every character drawn in face.
    def face_visible(out, face):
        return (face + "visib" in out
                or all(face + ch in out for ch in "visib"))

    out = drive(keys, path, term="xterm")
    if not face_visible(out, "\x1b[37m\x1b[44m"):
        problems.append("8 colours: the region is not white on blue")
    out = drive(keys, path, term="xterm-256color")
    if not face_visible(out, "\x1b[48;5;20m"):
        problems.append("256 colours, dark background: the region is not on "
                        "blue3 (colour 20)")
    if "\x1b[30m\x1b[40mvisib" in out or "\x1b[38;5;0m" in out:
        problems.append("256 colours: the region text is drawn in black")
    return problems


def check_escape_quit():
    """ESC ESC ESC runs `keyboard-escape-quit' (`bindings.el:1222').

    The region is drawn first - the same white-on-blue run the region
    check asserts - and then the three escapes clear it.  A terminal's
    ESC is folded into the meta bit at read time, so this is the
    end-to-end proof of the literal escape chain: without it the second
    ESC is an M-ESC and the region stays.
    """
    path = "/tmp/pty-check-escape-quit.txt"
    with open(path, "w") as port:
        port.write("visible-region-text\n")
    keys = [C_a, b"\x00", C_f, C_f, C_f, C_f, C_f, b"\x1b\x1b\x1b"]
    out = drive(keys, path, term="xterm")
    problems = []
    face = "\x1b[37m\x1b[44m"
    if not (face + "visib" in out
            or all(face + ch in out for ch in "visib")):
        problems.append("the region was not drawn before ESC ESC ESC")
    final = screen_of(out)
    if "\x1b[37m\x1b[44m" in final:
        problems.append("ESC ESC ESC did not clear the region")
    return problems


def check_show_paren():
    """`show-paren-mode' highlights the matching paren after the idle delay.

    It is on by default (`paren.el''s `:init-value t'), the highlight is
    an overlay with the `show-paren-match' face (`paren.el:541'), and it
    appears from the *idle timer* - no keypress follows it. A theme gives
    the face a background no other face has, so the exact 24-bit SGR in
    the stream is the proof that the overlay was drawn, and a terminal
    claiming truecolor is what lets it be exact.

    At point 2 of "x(abc)" (after the `x', before the `(') both parens
    are highlighted; before the `C-f' there is no paren next to point and
    no such colour.
    """
    themes = tempfile.mkdtemp(prefix="pty-check-paren-themes-")
    open(os.path.join(themes, "show-paren-probe-theme.scm"), "w").write(
        '(define-theme show-paren-probe "A colour no other face has.")\n'
        '(custom-theme-set-faces\n'
        " 'show-paren-probe\n"
        '  \'(show-paren-match ((#t (:background "#123456")))))\n'
        "(provide-theme 'show-paren-probe)\n")
    config = tempfile.mkdtemp(prefix="pty-check-paren-")
    os.makedirs(os.path.join(config, "schemacs"))
    open(os.path.join(config, "schemacs", "init.scm"), "w").write(
        NO_SPLASH_INIT
        + "(import (schemacs theme))\n"
        + '(*custom-theme-load-path* (cons "%s" (*custom-theme-load-path*)))\n'
          % themes
        + "(load-theme 'show-paren-probe #t)\n")
    path = "/tmp/pty-check-show-paren.txt"
    open(path, "w").write("x(abc)\n")
    problems = []
    out = drive([C_x + C_f, C_a, C_k, path.encode(), RET,
                 WAIT(b"x(abc)"), C_f, ("sleep", 0.4)],
                path, config=config, term="xterm-256color",
                colorterm="truecolor")
    if "\x1b[48;2;18;52;86m" not in out:
        problems.append("show-paren did not draw the matching paren in the "
                        "theme's colour after the idle delay (screen %r)"
                        % out[-400:])
    return problems


def check_blink_paren():
    """Typing a close paren shows its off-screen opener in the echo area.

    `blink-paren-post-self-insert-function' is on `post-self-insert-hook'
    (`simple.el:9777') and calls `blink-matching-open', which - when the
    opener is not visible - says "Matches " and the opener's line
    (`simple.el:9689'). The file has its `(' on the first line and the
    editor is sent to the end before the `)' is typed, so the opener is
    off screen. `show-paren-mode' being on does not suppress this: the
    echo-area branch is outside its guard in Emacs too.
    """
    path = "/tmp/pty-check-blink-paren.txt"
    with open(path, "w") as port:
        port.write("(\n" + "abc\n" * 40)
    M_x = b"\x1b" + b"x"
    M_GT = b"\x1b" + b">"

    def plain(text):
        text = re.sub(r"\x1b\[[0-9;?]*[ -/]*[@-~]", "", text)
        return re.sub(r"\x1b[()][A-Z0-9]", "", text)

    problems = []
    out = drive([C_x + C_f, C_a, C_k, path.encode(), RET,
                 WAIT(b"abc"), M_GT, b")", ("sleep", 0.3)],
                path)
    screen = plain(screen_of(out))
    if "Matches (" not in screen:
        problems.append("typing a close paren did not show the off-screen "
                        "opener (screen %r)" % screen[-400:])
    return problems


def check_show_paren_context():
    """An off-screen opener is shown in the echo area; a visible one is not.

    `show-paren-function' asks `pos-visible-in-window-p' about the opener
    and, when it is not fully visible, `minibuffer-message`s "Matches "
    and the opener's line (`paren.el:553-577'). The option is off by
    default, so the init turns it on. The tail of the condition - a
    partially visible row whose off-window sliver is under a quarter of
    the default font height - cannot arise on a terminal, where every
    row is a whole cell; `test/apps/tty-editor-test.scm`'s
    `pos_visible` group pins the geometry with a synthetic tall row.
    """
    config = tempfile.mkdtemp(prefix="pty-check-paren-context-")
    os.makedirs(os.path.join(config, "schemacs"))
    open(os.path.join(config, "schemacs", "init.scm"), "w").write(
        NO_SPLASH_INIT
        + "(import (schemacs paren))\n"
        + "(*show-paren-context-when-offscreen* #t)\n")
    M_GT = b"\x1b" + b">"
    C_p = b"\x10"

    def plain(text):
        text = re.sub(r"\x1b\[[0-9;?]*[ -/]*[@-~]", "", text)
        return re.sub(r"\x1b[()][A-Z0-9]", "", text)

    problems = []
    path = "/tmp/pty-check-paren-context-off.txt"
    with open(path, "w") as port:
        port.write("(\n" + "abc\n" * 40 + ")\n")
    out = drive([C_x + C_f, C_a, C_k, path.encode(), RET,
                 WAIT(b"abc"), M_GT, C_p, C_e, WAIT(b"Matches (")],
                path, config=config)
    if "gave up waiting" in out:
        problems.append("the off-screen opener's context never appeared "
                        "(screen %r)" % plain(screen_of(out))[-400:])
    elif "Matches (" not in plain(screen_of(out)):
        problems.append("the off-screen opener's context is not in the "
                        "echo area (screen %r)"
                        % plain(screen_of(out))[-400:])

    path = "/tmp/pty-check-paren-context-on.txt"
    with open(path, "w") as port:
        port.write("(\nabc\n)\n")
    out = drive([C_x + C_f, C_a, C_k, path.encode(), RET,
                 WAIT(b"abc"), M_GT, C_p, C_e, ("sleep", 0.5)],
                path, config=config)
    if "Matches" in plain(screen_of(out)):
        problems.append("a fully visible opener still showed the context "
                        "(screen %r)" % plain(screen_of(out))[-400:])
    return problems


def check_continuation():
    """A line wider than the window CONTINUES on the row below.

    `truncate-lines' is nil by default, so Emacs wraps: the row ends with
    `\' - its continuation glyph - and the rest of the line is on the
    next screen row, moving the following buffer lines down. Cutting the
    line off instead is the *other* thing, `truncate-lines' being on, and
    its glyph is `$' (`produce_special_glyphs', xdisp.c:33200 and :33287).

    The marker alone cannot tell the two apart - a truncated 100-column
    line and a wrapped one both show 79 `X' and a `\' - so what this
    checks is the row *below*, which is where they differ. That is
    exactly how this was wrong: the marker was right and the rest of the
    line was missing.
    """
    path = "/tmp/pty-check-continuation.txt"
    with open(path, "w") as port:
        port.write("X" * 100 + "\nSECOND\n")
    rows = screen_of(drive([], path)).split("\n")
    problems = []
    if not rows or rows[0][79:80] != "\\":
        problems.append("a wrapped line did not end with \\ in its last "
                        "cell: %r" % (rows[0][70:80] if rows else None))
    if len(rows) < 2 or rows[1][:21] != "X" * 21:
        problems.append("the rest of the wrapped line is not on the row "
                        "below: %r" % (rows[1][:30] if len(rows) > 1 else None))
    if len(rows) < 3 or "SECOND" not in rows[2]:
        problems.append("the next buffer line did not follow the wrapped "
                        "one: %r" % (rows[2][:30] if len(rows) > 2 else None))
    return problems


def check_mode_line_eol():
    """A visited CRLF file reports its DOS convention in the mode line."""
    path = "/tmp/pty-check-mode-line-dos.txt"
    with open(path, "wb") as port:
        port.write(b"one\r\ntwo\r\n")
    screen = screen_of(drive([], path))
    if "(DOS)" not in screen:
        return ["a CRLF buffer's mode line did not show (DOS)"]
    return []


def check_wide_columns():
    """A wide character takes two columns, and the mode line says so.

    A CJK character is one character and two screen columns.  The editor
    draws the text correctly either way - the terminal knows the real
    width - so the visible symptom of counting characters instead of
    columns is a *position* being wrong, and the mode line's column
    indicator (`%c', Emacs's `(current-column)') is the one that is
    readable as text.

    Point is put after the wide character (two C-f), so the screen column
    is 3: `x' is one cell and the wide character is two.  Counting
    characters would say 2.  The same line is checked at the start, where
    both answers are 0, so that a mode line which never reported a column
    at all could not pass.
    """
    path = "/tmp/pty-check-wide.txt"
    with open(path, "w") as port:
        port.write("x中y|Z\n")
    problems = []
    screen = screen_of(drive([], path))
    if "(1,0)" not in screen:
        problems.append("the mode line did not start at column 0: %s"
                        % [row for row in screen.split("\n") if "(1," in row])
    screen = screen_of(drive([C_f, C_f], path))
    if "(1,3)" not in screen:
        problems.append("after a wide character the column is not 3 "
                        "(one cell for x, two for the CJK character): %s"
                        % [row for row in screen.split("\n") if "L1" in row])
    return problems


def check_m_x():
    """M-x reads a command name, completes it, and runs it.

    `execute-extended-command' (M-x) completes the name against the
    command obarray - the list of `defcommand' commands - and runs it
    as a key would.  Here a name with no completion match is typed
    whole and RET runs it (the message is observable), and a prefix
    completes to the command.
    """
    path = "/tmp/pty-check-mx.txt"
    open(path, "w").write("hello\n")
    problems = []
    out = drive([b"\x1b", b"x", b"read-only-mode", b"\r"], path,
                settle=2.5)
    if "Read-Only mode enabled in current buffer" not in out:
        problems.append("M-x read-only-mode did not run the command "
                        "(no enabled message)")
    out = drive([b"\x1b", b"x", b"read-on", b"\t"], path, settle=2.5)
    # Read the reconstructed screen: completion replaces only the suffix
    # of the typed name (the common prefix stays on screen), and the face
    # run splits the prompt from the name in the raw stream.
    if "M-x read-only-mode" not in screen_of(out):
        problems.append("M-x completion: `read-on' TAB did not complete to "
                        "`read-only-mode'")
    return problems


def check_text_scale_command():
    """`M-x global-text-scale-adjust' exists in an editor someone started.

    The commands are `face-remap.el`'s and live in `(schemacs
    face-remap)`. **A library nobody imports is never loaded**, and an
    editor that never loads that one has no `global-text-scale-adjust`
    and no `text-scale-*`: this check is what notices when a front end
    leaves it off the list of libraries it loads for their bindings.
    (The boot also loads it, through `(schemacs imports)` - so a
    plain `se` had it all along; a user with their own `imports.scm` does
    not, which is why the front ends name it themselves.)

    `global-text-scale-adjust` does nothing on a terminal - it is
    graphic-only in Emacs too, "a terminal has one font" - so what is
    asserted of it is that the name is *there*. `text-scale-increase`
    does have something to show on a terminal: the **lighter** `+1` in the
    mode line, because the mode's `:lighter` is a space and the value of
    `text-scale-mode-lighter`, and the construct is evaluated when the
    mode line is drawn. That also exercises the minor-mode machinery this
    needed - a buffer-local mode variable and a *list* lighter.
    """
    import re as _re
    path = "/tmp/pty-check-text-scale.txt"
    open(path, "w").write("scale\n")
    problems = []

    out = drive([b"\x1b", b"x", b"global-text-s", b"\t"], path,
                settle=2.5)
    if "global-text-scale-adjust" not in screen_of(out):
        problems.append("M-x did not complete `global-text-s' to "
                        "`global-text-scale-adjust': the library that "
                        "defines it is not loaded by the front end")

    out = drive([b"\x1b", b"x", b"global-text-scale-adjust", b"\r"], path,
                settle=2.5)
    for bad in ("No match", "Undefined", "error:"):
        if bad in out:
            problems.append("running global-text-scale-adjust said %r: %r"
                            % (bad, out[-300:]))

    # The buffer-local scaling, whose lighter the mode line shows.
    out = drive([b"\x1b", b"x", b"text-scale-increase", b"\r"], path,
                settle=2.5)
    mode = [r for r in screen_of(out).split("\n") if MODE_LINE_RE.search(r)]
    if not mode or "+1" not in mode[-1]:
        problems.append("M-x text-scale-increase did not put `+1` in the "
                        "mode line: %r" % (mode[-1][:80] if mode else None,))
    return problems


def check_isearch_highlight():
    """Search and check the matches are drawn with something.

    GNU Emacs highlights what a search found - the `isearch' face on the
    match point is on, `lazy-highlight' on the others - so a screen whose
    attributes are the same during a search as without one means the
    renderer is not being told what to draw.  That is the check on the
    whole chain: the search commands publish `*search-highlight*', the
    display turns the position into a face, `merge-face_vectors' resolves
    it, `realize_tty_face' folds it down and a colour pair is made.

    Asserting *which* attributes is deliberately not done here: on this
    terminal the `isearch' face is cyan on magenta, but that comes from
    Emacs's own spec, the number of colours the terminal reports and the
    nearest-colour approximation, and a test that pinned the escape
    sequence would break when any of those changed rather than when
    something was wrong.  What is asserted is the part that must hold
    whatever the palette: a search draws something no other screen does.
    """
    path = "/tmp/pty-check-isearch.txt"
    open(path, "w").write("alpha beta alpha gamma alpha\n")
    # the *text* row's attributes, not the whole screen's: the echo area
    # carries the search prompt, so a screen-wide set differs for any
    # search at all and would call the prompt a highlight.
    searched = row_attrs(drive([C_s, b"alpha"], path), 0)
    plain = row_attrs(drive([], path), 0)
    if not (searched - plain):
        return ["a search draws the same text attributes as no search at all: "
                "matches are not being drawn (is *search-highlight* set, and "
                "does the face reach the renderer?)"]
    return []


def check_prompt_after_delete_other_windows():
    """C-x 1 then C-x C-f: the prompt is drawn and typing shows.

    Reported by Chris, from a two-window start (a file on the command
    line and the splash below it): after `C-x 1` a `C-x C-f` put the
    prompt somewhere that was never drawn - the row kept the last message
    ("Theme set to osha-jade" in his run) with the cursor after it, and
    typed characters were invisible.

    The cause was `delete-other-windows`: it rebuilt the frame's window
    list as `(list window)`, dropping the *minibuffer window*, which this
    tree keeps in the same flat list (`new-frame-on` makes its windows
    deliberately, as `make_frame` does). The redisplay walks that list,
    so nothing drew the prompt's row afterwards - and the cursor, placed
    from the window's stale matrix, sat at the end of the message that
    was last painted there.

    Asserted: the prompt is on the last row *with the typed characters in
    it*, after the C-x 1, from a two-window start.
    """
    path = "/tmp/pty-check-dow.txt"
    open(path, "w").write("hello world\n")
    # no init: the splash makes the second window this is about
    config = tempfile.mkdtemp()
    out = pc_drive = drive([C_x, b"1", C_x, C_f, b"abc"], path, config=config)
    echo = screen_of(out).split("\n")[-1]
    if "Find file: " not in echo:
        return ["after C-x 1, C-x C-f did not put the prompt on the last "
                "row: %r" % echo]
    if "/tmp/abc" not in echo and "abc" not in echo:
        return ["the prompt did not show what was typed into it: %r" % echo]
    return []


def check_font_lock_scheme():
    """A .scm file is coloured, and a .txt file is not.

    The whole chain this pass built: `find-file' -> `normal-mode' ->
    `set-auto-mode' -> `auto-mode-alist' -> `scheme-mode' ->
    `font-lock-defaults' -> the syntactic pass and the keyword regexps ->
    a face -> an SGR sequence on the terminal.  The same text in two
    files is the control: if the `.scm' row draws the same attributes as
    the `.txt' row, nothing in that chain ran.

    Which attributes is deliberately not asserted, for the reason
    `check_isearch_highlight` gives: they come from the face specs, the
    terminal's colour count and the nearest-colour approximation.
    """
    text = "(define (foo x) ; hi\n  \"s\" (+ x 1))\n"
    scm = "/tmp/pty-check-font-lock.scm"
    txt = "/tmp/pty-check-font-lock.txt"
    open(scm, "w").write(text)
    open(txt, "w").write(text)
    coloured = row_attrs(drive([], scm), 0)
    plain = row_attrs(drive([], txt), 0)
    if coloured == plain:
        return ["a .scm file draws the same text attributes as a .txt file: "
                "the mode was not chosen or nothing was fontified (row %r)"
                % (sorted(coloured),)]
    if not coloured:
        return ["a .scm file draws no text attributes at all"]
    return []


def check_c_mode():
    """A .c file opens in `c-mode`, and TAB indents by the gnu style.

    The cc-mode milestone end to end: `find-file' -> `set-auto-mode' ->
    `auto-mode-alist' -> the mode's autoload -> `c-initialize-cc-mode' and
    `c-basic-common-init' -> `c-indent-line', plus the mode line Emacs
    31.1 draws for it ("C/*l", measured in `emacs -Q --batch').
    `int main (void) {`'s body is two columns in with the default gnu
    style, on Emacs and here.

    The mode line is also what tells the *mode* apart from the text: a
    file that opened in fundamental-mode would indent nothing and say
    "(Fundamental)".
    """
    C_n = b"\x0e"
    path = "/tmp/pty-check-cmode.c"
    open(path, "w").write("int main (void)\n{\nreturn 0;\n}\n")
    out = drive([C_n, C_n, TAB], path)
    screen = screen_of(out)
    problems = []
    if "C/*l" not in screen:
        problems.append("the mode line does not say C/*l (the mode was "
                        "not chosen): %r" % screen.split("\n")[-3:])
    rows = [r for r in screen.split("\n") if "return 0;" in r]
    if not rows:
        problems.append("the return line is not on screen: %r" % screen[-200:])
    elif not rows[0].startswith("  return 0;"):
        # Leading blanks are drawn as spaces, so the row's own text tells
        # the indentation; a tab would show as spaces too.
        problems.append("TAB did not indent the line by two columns: %r"
                        % rows[0])
    return problems


def check_c_mode_eof_comment():
    """Opening a C file that ends inside a block comment must not hang.

    The find-decl literal-skip loop (`c-find-decl-prefix-search',
    cc-engine.el:6330) had a misplaced parenthesis in its port: the
    `(and (< (point) cfd-limit) (c-got-face-at ...))' that is the loop's
    condition sat in the *`unless` body's* position, so the loop's test
    was the `unless` alone - always true - and the editor spun for ever
    the first time it fontified a C buffer whose text ends inside an
    unterminated `/* ... */'. The screen stayed blank, which is what
    "opening a .c file hangs" looked like.
    """
    path = "/tmp/pty-check-cmode-eof.c"
    # The shape that triggers it: a header comment long enough that the
    # declaration search's 1000-character lookback stays inside it, a few
    # includes, then a block comment containing a decl-prefix character
    # (the comma) and running to the end of the buffer.  Measured: this
    # file spins the unfixed editor and fontifies in milliseconds here.
    header = ("/* header comment "
              + "lorem ipsum dolor sit amet consectetur adipiscing elit "
                "sed do eiusmod tempor " * 20
              + "*/\n")
    includes = ("#include <config.h>\n#include <errno.h>\n"
                "#include <binary-io.h>\n#include \"lisp.h\"\n")
    tail = ("/* the first element, is used for the outermost minibuffer "
            "invocation, the next element is used for a recursive "
            "minibuffer invocation, etc.\n")
    open(path, "w").write(header + includes + tail)
    # The modified flag in the mode line ("-UU-:**-") is the mark of the
    # redisplay *after* the insertion: the first screen shows "-UU-:---"
    # until the character is in the buffer.  Waiting for it, rather than
    # letting the quiet window decide, is what makes a slow redraw a slow
    # redraw and a hung editor a failure.
    out = drive([b"a", WAIT(b"-UU-:**-")], path)
    screen = screen_of(out)
    problems = []
    # The give-up marker contains the text that was waited for, so it is
    # tested first - a check that asserts on its own WAIT text passes on
    # a timeout.
    if "gave up waiting" in out:
        problems.append("the editor never redrew after the key (the "
                        "literal-skip loop hung): %r" % screen[-200:])
    if "C/*l" not in screen:
        problems.append("the C buffer never drew: %r" % screen[-200:])
    if "Wrong type argument" in screen:
        problems.append("an error reached the echo area: %r"
                        % [r for r in screen.split("\n") if "Wrong" in r])
    return problems



def check_c_menu():
    """A .c file's buffer contributes its C menu to the menu bar.

    `easy-menu-define' in `c-mode' (`cc-mode.el:2880') binds
    `[menu-bar c]' into `c-mode-map' with the items of `c-mode-menu';
    the terminal's menu bar draws the buffer's maps as the frame's first
    row (`display_menu_bar`), and F10 plus the arrow keys walk them. The
    bar is on only under `MENUBAR_CONFIG_HOME'.
    """
    path = "/tmp/pty-check-cmenu.c"
    open(path, "w").write("int a;\n")
    problems = []
    out = drive([], path, config=MENUBAR_CONFIG_HOME)
    rows = screen_of(out).split("\n")
    if not rows:
        problems.append("no screen")
    else:
        names = rows[0].split()
        if "C" not in names:
            problems.append("the menu bar has no C menu: %r" % (rows[0],))
        if not all(n in names for n in ("File", "Edit")):
            problems.append("the global menus are missing: %r" % (rows[0],))
    # F10 opens File; five rights reach the C menu: Edit, Options,
    # Buffers and Tools sit between them, and the buffer's map
    # contributes C after the global menus. (`menu-bar-final-items`
    # keeps Help last of all.) The count is the bar's, so it moves when
    # the bar gains a menu - the row above is the check that the global
    # menus are there.
    screen = screen_of(drive([b"\x1b[21~", b"\x1bOC", b"\x1bOC", b"\x1bOC",
                              b"\x1bOC", b"\x1bOC"],
                             path, config=MENUBAR_CONFIG_HOME))
    if "Comment Out Region" not in screen:
        problems.append("the C menu did not drop down: %r"
                        % screen.split("\n")[-4:])
    return problems


def check_options_menu():
    """The Options menu toggles a mode through the real tty menu.

    F10 opens File; two rights reach Options; thirteen downs reach its
    last item, Show/Hide, whose first *visible* item on a terminal is Tab
    Bar (Tool Bar is hidden by `:visible (display-graphic-p)`). RET opens
    the submenu and RET again activates Tab Bar, which puts the tab bar
    row on the screen - a change only the menu could have made. The
    counts are the menu's, so they move when an item is added ahead of
    Show/Hide (thirteen is: the mark/paren pair, Line Wrapping, Default
    Search Options, Blink Cursor, the debugger pair, Multilingual and
    Show/Hide itself); the assertion is the row, not the path.
    """
    path = "/tmp/pty-check-options.txt"
    open(path, "w").write("hello\n")
    F10, RIGHT, DOWN, RET = b"\x1b[21~", b"\x1bOC", b"\x1bOB", b"\r"
    problems = []
    before = screen_of(drive([], path, config=MENUBAR_CONFIG_HOME))
    rows = before.split("\n")
    if any("pty-check-options.tx|" in row for row in rows):
        problems.append("the tab bar was already showing: %r" % rows[:3])
    keys = [F10, RIGHT, RIGHT] + [DOWN] * 13 + [RET, RET]
    after = screen_of(drive(keys, path, config=MENUBAR_CONFIG_HOME))
    rows = after.split("\n")
    if not any("pty-check-options.tx|" in row for row in rows[:3]):
        problems.append("the Tab Bar toggle did not put the bar up: %r"
                        % rows[:4])
    if not any("hello" in row for row in rows[:4]):
        problems.append("the buffer's text moved off the top: %r" % rows[:4])
    if "Options" not in rows[0]:
        problems.append("the menu bar itself is gone: %r" % rows[0])
    return problems


def check_search_menu():
    """Edit -> Search -> String Forward... searches nonincrementally.

    F10 opens the bar at File, Right reaches Edit, seven downs land on
    Search (its seventh selectable item: a top-level menu opens with
    *nothing* selected, so the first Down takes the first item - a
    submenu, by contrast, opens with its first item selected). RET opens
    the submenu, and a second RET runs
    `nonincremental-search-forward`. The prompt reads a string, RET
    searches it, and the mode line must say L2 - "beta" occurs only on
    the second line. What only this path exercises: the menu item's
    dispatch, the command's `s` interactive spec, and that the search
    records itself on `search-ring` (Repeat would need it).
    """
    path = "/tmp/pty-check-search-menu.txt"
    open(path, "w").write("alpha\nbeta alpha\n")
    F10, RIGHT, DOWN, RET = b"\x1b[21~", b"\x1bOC", b"\x1bOB", b"\r"
    problems = []
    keys = ([F10, RIGHT] + [DOWN] * 7 + [RET, RET,
            WAIT(b"Search for string"), b"beta", RET])
    out = drive(keys, path, config=MENUBAR_CONFIG_HOME)
    rows = screen_of(out).split("\n")
    if "Search for string" not in out:
        problems.append("the string prompt never appeared")
    elif not any("L2" in row for row in rows):
        problems.append("the search did not move point to the second line: %r"
                        % rows[-4:])
    return problems


def check_describe_face():
    """The Help menu's Describe Face... runs `describe-face` end to end.

    F10 opens the bar at File; five rights reach Help (whose one item is
    Describe), Down selects it and RET opens the submenu, and five downs
    land on "Describe Face..." - the sixth item of the Describe menu (and
    the item order is pinned in `menu-bar-menus-test.scm`). The prompt
    then reads a face through `read-face-name`, and *Help* must show the
    sample and the attribute table - output only `describe-face` draws.

    What this covers that the unit tests cannot: the menu item's
    dispatch, the interactive spec (the `read-face-name` prompt and its
    completion), and `help--window-setup`'s `standard-output` binding,
    all through the real command loop. It was seen failing with the
    `completing-read` argument order wrong - the prompt never appeared
    and the typed keys went into the file.
    """
    path = "/tmp/pty-check-describe-face.txt"
    open(path, "w").write("hello\n")
    F10, RIGHT, DOWN, RET = b"\x1b[21~", b"\x1bOC", b"\x1bOB", b"\r"
    problems = []
    keys = ([F10] + [RIGHT] * 5 + [DOWN, RET] + [DOWN] * 5 + [RET,
            WAIT(b"Describe face"), b"bold", RET])
    out = screen_of(drive(keys, path, config=MENUBAR_CONFIG_HOME))
    rows = out.split("\n")
    if not any("Face: bold (sample)" in row for row in rows):
        problems.append("the Help window does not describe the face: %r"
                        % rows[-8:])
    elif not any("Documentation:" in row for row in rows):
        problems.append("the face's documentation is missing: %r" % rows[-8:])
    elif not any("Family: unspecified" in row for row in rows):
        problems.append("the attribute table is missing: %r" % rows[-8:])
    if not any("*Help*" in row for row in rows):
        problems.append("no Help window is showing: %r" % rows[-6:])
    return problems


def check_java_mode():
    """A .java file opens in `java-mode' through the mode autoload.

    `files.scm`'s `%mode-autoloads' is what loads cc-mode for
    `auto-mode-alist`'s `.java` entry, and the mode line Emacs 31.1
    draws for it is "Java//l" (`c-update-modeline`, measured in
    `emacs -Q --batch'). The class name's and method name's faces -
    the declaration-fontification bug the class-bit fix repaired - are
    pinned face for face by `cc-fonts-test.scm` and `cc-mode-test.scm`;
    a terminal screen in text mode cannot show them.
    """
    path = "/tmp/pty-check-java.java"
    open(path, "w").write("public class C {\n    static void foo () { }\n}\n")
    screen = screen_of(drive([], path))
    problems = []
    if "Java//l" not in screen:
        problems.append("the mode line does not say Java//l (the mode was "
                        "not chosen): %r" % screen.split("\n")[-3:])
    if "public class C" not in screen:
        problems.append("the file's text is not on screen: %r"
                        % screen[-200:])
    return problems


def check_objc_mode():
    """A .m file opens in `objc-mode' through the mode autoload.

    `files.scm`'s `%mode-autoloads` loads cc-mode for `auto-mode-alist`'s
    `.m` entry; Emacs 31.1's own `.m` path is `octave-maybe-mode`, which
    picks `objc-mode` for a non-Octave file, and the mode line it draws
    is "ObjC//l". The face runs are pinned by `cc-mode-test.scm`.
    """
    path = "/tmp/pty-check-objc.m"
    open(path, "w").write("@interface Foo : NSObject\n@end\n")
    screen = screen_of(drive([], path))
    problems = []
    if "ObjC//l" not in screen:
        problems.append("the mode line does not say ObjC//l (the mode was "
                        "not chosen): %r" % screen.split("\n")[-3:])
    if "@interface Foo" not in screen:
        problems.append("the file's text is not on screen: %r"
                        % screen[-200:])
    return problems


def check_awk_mode():
    """A .awk file opens in `awk-mode' through the mode autoload.

    `files.scm`'s `%mode-autoloads` loads cc-mode for `auto-mode-alist`'s
    `.awk` entry, whose mode body uses `cc-awk.scm`'s syntax table; the
    mode line it draws is "AWK//l" and the keyword face comes from
    `awk-font-lock-keywords`. The face runs are pinned by
    `cc-mode-test.scm`.
    """
    path = "/tmp/pty-check-awk.awk"
    open(path, "w").write("BEGIN { print \"hi\" }\n")
    screen = screen_of(drive([], path))
    problems = []
    if "AWK//l" not in screen:
        problems.append("the mode line does not say AWK//l (the mode was "
                        "not chosen): %r" % screen.split("\n")[-3:])
    if "BEGIN { print" not in screen:
        problems.append("the file's text is not on screen: %r"
                        % screen[-200:])
    return problems


def check_groovy_mode():
    """A .groovy file opens in `groovy-mode' through the mode autoload.

    `files.scm`'s `%mode-autoloads' names the `schemacs/external' library
    for `auto-mode-alist`'s `.groovy` entry - the same `;;;###autoload`
    arrangement Emacs's package autoloads give it. The mode line shows
    the mode's own "Groovy" (a `define-derived-mode`, so no
    `c-update-modeline` suffix), and the shebang line is a comment
    because of the mode's syntax-propertize rule. The face runs are
    pinned by `groovy-mode-test.scm`'s highlight group.
    """
    path = "/tmp/pty-check-groovy.groovy"
    open(path, "w").write("#!/usr/bin/env groovy\ndef foo() {\n    println 'hi'\n}\n")
    screen = screen_of(drive([], path))
    problems = []
    if "(Groovy)" not in screen:
        problems.append("the mode line does not say Groovy (the mode was "
                        "not chosen): %r" % screen.split("\n")[-3:])
    if "println" not in screen:
        problems.append("the file's text is not on screen: %r"
                        % screen[-200:])
    return problems


def check_process_output():
    """A subprocess's output is read and drawn while the editor is idle.

    `src/process.c`'s whole reason to exist: the read loop is a
    `select` over the keyboard *and* the process descriptors
    (`compute_input_wait_mask` + `pselect`), the filters run from that
    wait, and the redisplay follows - so a program that speaks on its
    own appears without a keystroke. The init starts `sh' on the pty,
    the keys show its buffer, and then nothing is sent: the text and the
    default sentinel's "Process live finished" must both turn up on
    their own. (Emacs's own answer for the same program.)
    """
    d = tempfile.mkdtemp(prefix="pty-proc-")
    cfg = os.path.join(d, "xdg")
    os.makedirs(os.path.join(cfg, "schemacs"))
    # **The blink timer is off here, and that is load-bearing**: with it
    # on, a blink wake redraws the frame every half second and the
    # process's text would appear even with no process servicing at all
    # (measured - this check passed with the servicing removed until the
    # init turned blinking off, which `NO_SPLASH_INIT` does).
    open(os.path.join(cfg, "schemacs", "init.scm"), "w").write(
        NO_SPLASH_INIT
        + "(import (schemacs process) (schemacs buffer))\n"
        + "(start-process \"live\" (get-buffer-create \"*live*\")\n"
        + "  \"/bin/sh\" \"-c\" \"sleep 2; echo PROC-OUTPUT-LIVE\")\n")
    path = os.path.join(d, "f.txt")
    open(path, "w").write("hello\n")
    screen = screen_of(drive([C_x, b"b", WAIT(b"Switch to buffer"),
                              b"*live*", b"\r",
                              WAIT(b"PROC-OUTPUT-LIVE"),
                              WAIT(b"Process live finished")],
                             path, config=cfg))
    problems = []
    # **The marker is the literal text, not the WAIT_TIMED_OUT template.**
    # Testing the template never matches (it holds `%r`), which made this
    # check pass on screens that contain nothing but the two markers -
    # measured while verifying that it fails without the servicing.
    if "gave up waiting" in screen:
        problems.append("the editor drew nothing while idle: %r" % screen)
    else:
        if "PROC-OUTPUT-LIVE" not in screen:
            problems.append("the process output is not on screen: %r"
                            % screen[-200:])
        if "Process live finished" not in screen:
            problems.append("the sentinel's message is not on screen: %r"
                            % screen[-200:])
    return problems


def check_c_mode_space():
    """Typing a space in a C buffer must not raise.

    `c-mode` sets `abbrev-mode` t, as Emacs's own `(setq abbrev-mode t)`
    does (`cc-mode.el:2934`), so `internal_self_insert`'s
    `expand-abbrev` runs on the space that follows a word. The port's
    `abbrev--before-point` had a Scheme `when` where Elisp has one:
    when no abbrev is before point the `when` answered the unspecified
    value - which is *true* - so `abbrev--default-expand` ran
    `(list-ref #<unspecified> 0)` and the echo area said "Wrong type
    argument in position 1: #<unspecified>", and the space was never
    inserted. Opening the file and pressing the keys is the whole
    reproduction; the buffer text and the echo area are the assertions.
    """
    path = "/tmp/pty-check-cmode-space.c"
    open(path, "w").write("int f (void);\n")
    # `void ' at point 1 gives "void int f (void);". The wait is for the
    # mode line's column: after "void" point is at column 4, and the
    # space - which the broken editor never inserted, because the raise
    # came first - leaves it at column 5. A text wait cannot be used
    # here: font-lock puts escape sequences between "void" and "int",
    # so the raw stream holds no contiguous "void int".
    out = drive([b"v", b"o", b"i", b"d", b" ", WAIT(b"All (1,5)")], path)
    screen = screen_of(out)
    problems = []
    if "gave up waiting" in out:
        problems.append("the space never reached the buffer: %r"
                        % screen[-200:])
    if "Wrong type argument" in screen:
        problems.append("an error reached the echo area: %r"
                        % [r for r in screen.split("\n") if "Wrong" in r])
    if "void int f (void)" not in screen:
        problems.append("the typed text is not in the buffer: %r"
                        % screen[-200:])
    return problems


def check_scm_open():
    """Opening a large .scm file must stay at the top, unmodified.

    Two departures in `src/syntax.c`'s port made a Scheme buffer jump and
    dirty itself a moment after it was opened (2026-11-25):

    * `find_defun_start` (`syntax.c:585`) asks `syntax-ppss` for the
      start of the enclosing comment, and `syntax-ppss` moves point to
      its argument; the C restores the old point right after the call
      (`:606`) and the port did not.  `show-paren` runs that backward
      scan from its idle timer, so the cursor landed on the comment the
      scan had parsed to - about 10% into `schemacs/charset.scm`.
    * `syntax-propertize` must run under `with-silent-modifications`;
      the port bound the two inhibit flags but neither the undo list nor
      the modified flag, so the same scan left the buffer modified and
      the mode line read `-UU-:**-` on a file nobody had changed.

    The user's keys are the reproduction: `C-x C-f` the file, then
    leave the editor idle - the jump and the `**` arrive about a second
    later from `show-paren`'s timer.  Measured on the unfixed tree: the
    view was at `10% (149,70)` with `-UU-:**-`; fixed: at the top with
    `-UU-:---`.
    """
    path = os.path.join(REPO, "schemacs/charset.scm")
    out = drive([C_x + C_f, WAIT(b"Find file:"), C_a, C_k,
                 path.encode(), RET, WAIT(b"charset.scm"),
                 ("sleep", 3.0)], None)
    screen = screen_of(out)
    problems = []
    # The give-up marker contains the text that was waited for; test it
    # first (the file's rule: a check that asserts on its own WAIT text
    # passes on a timeout).
    if "gave up waiting" in out:
        problems.append("the file never drew: %r" % screen[-200:])
    # With Column Number mode on - the harness's init turns it on - the
    # position construct draws `Top (1,0)`; the word is what says the
    # window's start is `point-min`.
    if "Top " not in screen:
        problems.append("the view moved off the top of the file: %r"
                        % [r for r in screen.split("\n")
                           if "charset.scm" in r or " L" in r][:4])
    if ":**" in screen:
        problems.append("the buffer was marked modified by opening it: %r"
                        % [r for r in screen.split("\n") if ":**" in r])
    return problems


def check_isearch_ring():
    """C-s C-s searches for the last search's string.

    GNU Emacs's `isearch-repeat` (`isearch.el:1953'): with an empty search
    string, "use last one" - the head of `search-ring', which
    `isearch-done` fills when a search exits. This tree had no ring, so a
    second C-s in a fresh search did nothing at all: the search stayed
    empty and said "failing I-search".

    The file has the pattern twice, so the second search must land on the
    *second* occurrence: the mode line's column is what tells them apart
    ((1,15), not (1,7)).
    """
    path = "/tmp/pty-check-ring.txt"
    open(path, "w").write("one 111 two 111 three\n")
    out = drive([C_s, b"1", b"1", b"1", WAIT(b"I-search: 111"), RET,
                 C_s, C_s, WAIT(b"(1,15)"), RET], path)
    # **The give-up marker contains the text that was waited for** - it
    # reads "[[harness: gave up waiting for b'(1,15)']]" - so the marker
    # itself has to be tested first, or this passes on a timeout. (It did:
    # the ring-less tree "passed" because the marker held the string.)
    if "gave up waiting" in out:
        return ["C-s C-s did not search for the last search's string: the " + \
                "point never reached the second 111 (screen %r)" % out[-300:]]
    if "[No previous search string]" in out:
        return ["the ring was empty after a search: C-s C-s said " + \
                "\"[No previous search string]\""]
    # **M-p too, and as a *terminal* sends it**: ESC followed by `p`.
    # The search reads its own keys, below `read_key_sequence`, so it has
    # to fold the ESC prefix itself (`isearch-read-key`); before that the
    # ESC took the control-key exit and `M-p` ran undefined in the command
    # loop. `M-n`/`M-p` also compared the event with `(kbd "M-p")` - a
    # *vector* of events - which never matched.
    out = drive([C_s, b"1", b"1", b"1", WAIT(b"I-search: 111"), RET,
                 C_s, b"\x1b", b"p", WAIT(b"(1,15)"), RET], path)
    if "gave up waiting" in out:
        return ["C-s M-p did not walk the search ring (screen %r)"
                % out[-300:]]
    if "is undefined" in out:
        return ["C-s M-p ended the search and ran an undefined M-p: the " + \
                "ESC prefix is not being folded into a meta event"]
    return []


def check_isearch_regexp():
    """C-M-s starts a regexp search, and M-r / M-s w switch modes.

    GNU Emacs's `isearch-forward-regexp` (C-M-s) searches the string as a
    regexp (`isearch-regexp`), `isearch-toggle-regexp` (M-r and M-s r)
    switches a running search, and `isearch-toggle-word` (M-s w) switches
    to word mode. The prompt's prefix (`isearch--describe-regexp-mode`)
    names the mode in force, and a regexp match leaves point after what
    the regexp matched - `8+` matches all three 8s and ends at column 9.

    On a terminal C-M-s is ESC followed by C-s, which the command loop
    folds into one meta event; M-r and M-s are ESC and the character,
    which the *search* folds itself (`isearch-read-key`).
    """
    path = "/tmp/pty-check-regexp.txt"
    open(path, "w").write("alpha 888 beta\n")
    out = drive([ESC + C_s, b"8", b"+", WAIT(b"Regexp I-search: 8+"), RET,
                 WAIT(b"(1,9)")], path)
    if "gave up waiting" in out:
        return ["C-M-s did not start a regexp search, or the match did " +
                "not end at column 9 (screen %r)" % out[-300:]]
    # M-r switches a literal search to regexp mode; the prompt changes at
    # once and no new match is needed for it.
    out = drive([C_s, b"8", b"8", b"8", WAIT(b"I-search: 888"),
                 ESC + b"r", WAIT(b"Regexp I-search: 888"), RET], path)
    if "gave up waiting" in out:
        return ["M-r did not toggle the search to regexp mode " +
                "(screen %r)" % out[-300:]]
    # M-s w is the word mode; the C's prefix is "word ", capitalised with
    # the rest of the prompt.
    out = drive([C_s, b"b", b"e", b"t", b"a", WAIT(b"I-search: beta"),
                 ESC + b"s", b"w", WAIT(b"Word I-search: beta"), RET], path)
    if "gave up waiting" in out:
        return ["M-s w did not toggle the search to word mode " +
                "(screen %r)" % out[-300:]]
    return []


def check_isearch_line_end():
    """A search match at the end of a line is painted over the match only.

    GNU Emacs's `extend_face_id` (`xdisp.c:24429') fills the rest of the
    row with the last glyph's face only when the faces at the row's end
    say `:extend` (`merge_named_face`, `xfaces.c:2527'). `isearch` has no
    `:extend`, so the highlight stops at the match and the padding is back
    in the default face; this port carried the last glyph's face to the
    edge of the screen, painting the rest of the line in the search
    colour.

    Asserted as a *structure*, not a palette: after some occurrence of
    the matched text there is a face reset before the next space. When the
    highlight ran to the edge there was none - the row was one run.
    """
    path = "/tmp/pty-check-line-end.txt"
    open(path, "w").write("aaa 888\n")
    out = drive([C_s, b"8", b"8", b"8", WAIT(b"I-search: 888")], path)
    if "gave up waiting" in out:
        return ["the search never started (screen %r)" % out[-300:]]
    # A partial redraw writes only changed glyphs, so there may be no
    # contiguous `888` in the raw stream. What the check needs is that
    # no space on the text row is drawn while a face is active: if the
    # search face extended to the end of the row, the padding spaces
    # would be emitted with it.
    tail = out.rsplit("\x1b[2J", 1)[-1]
    row, active = 0, set()
    for chunk in re.split(r"(\x1b\[[0-9;]*[A-Za-z]|\x1b\(B|\r|\n|\x08)",
                          tail):
        if not chunk:
            continue
        if chunk == "\r":
            continue
        if chunk == "\n":
            row += 1
            continue
        if chunk == "\x08":
            continue
        if chunk.startswith("\x1b"):
            m = re.match(r"\x1b\[([0-9;]*)([A-Za-z])", chunk)
            if not m:
                continue
            nums = [int(x) for x in m.group(1).split(";") if x.isdigit()]
            cmd, n = m.group(2), (nums[0] if nums else 1)
            if cmd == "H":
                row = (nums[0] if nums else 1) - 1
            elif cmd == "d":
                row = (nums[0] if nums else 1) - 1
            elif cmd == "A":
                row -= n
            elif cmd == "B":
                row += n
            elif cmd == "m":
                if not nums or 0 in nums or 39 in nums or 49 in nums:
                    active = set()
                else:
                    active |= set(nums)
            continue
        if row == 0 and active and " " in chunk:
            return ["a search match at the end of a line is painted to the "
                    "end of the line: padding spaces drawn with a face "
                    "(screen %r)" % out[-300:]]
    return []


def check_occur():
    """M-x occur lists the lines matching a regexp, and RET goes to one.

    `occur` - `replace.el`'s, `list-matching-lines` - is the engine the
    tool bar's Show hits button runs. A terminal has no tool bar, so the
    command is driven from M-x; it splits the frame, numbers the matching
    lines and says how many matched. `RET` on a line goes to that
    occurrence in its source buffer - the mode line's column says the
    point is on the match.

    The assertions read the screen with the escape sequences *stripped*:
    the prefix column is drawn in `list-matching-lines-prefix-face` and
    the matches in `match`, so a face run can sit between `1:` and the
    line's text, which is why a raw `WAIT` on the whole line timed out
    with the line plainly on the screen.
    """
    path = "/tmp/pty-check-occur.txt"
    open(path, "w").write("alpha 888 beta\nsecond line\nthird 888 line\n")
    C_n = b"\x0e"
    M_x = b"\x1b" + b"x"

    def plain(text):
        text = re.sub(r"\x1b\[[0-9;?]*[ -/]*[@-~]", "", text)
        return re.sub(r"\x1b[()][A-Z0-9]", "", text)

    out = drive([M_x, b"occur", RET, WAIT(b"List lines matching regexp"),
                 b"888", RET, WAIT(b"*Occur*"), ("sleep", 0.5)], path)
    if "gave up waiting" in out:
        return ["M-x occur did not open an *Occur* window (screen %r)"
                % out[-300:]]
    text = plain(out)
    problems = []
    if '2 matches for "888"' not in text:
        problems.append("the header did not say `2 matches for \"888\"'")
    if "1:alpha 888 beta" not in text:
        problems.append("the first matching line was not drawn")
    if "2:second line" in text:
        problems.append("a non-matching line was listed")
    if "3:third 888 line" not in text:
        problems.append("the second matching line was not listed")
    # C-x o into the *Occur* window, down to the first match line, RET:
    # point goes to the `888' in the source buffer - current-column 6,
    # which is what Emacs's `%c' shows.
    out = drive([M_x, b"occur", RET, WAIT(b"List lines matching regexp"),
                 b"888", RET, WAIT(b"*Occur*"), C_x + b"o", C_n, RET,
                 ("sleep", 0.3)], path)
    if "gave up waiting" in out:
        problems.append("the second become-occur drive did not draw " + \
                        "the list (screen %r)" % out[-300:])
    elif "(1,6)" not in plain(out):
        problems.append("RET on an occurrence did not go to it: the " + \
                        "source buffer's mode line never read (1,6) (the " + \
                        "zero-based column of the match) " + \
                        "(screen %r)" % out[-300:])
    return problems


def check_isearch_multiline():
    """A match with a line break in it is highlighted.

    `C-j` is `isearch-printing-char` for a newline, so `C-s alpha C-j beta`
    searches for "alpha\\nbeta" and `search-forward` crosses the line break
    to find it. Emacs makes *one* overlay from the match's start to its
    end, so both halves are highlighted.

    This port could not do that while the renderer searched each drawn row
    for the pattern: a row's text has no line break in it, so a match
    spanning one was never found and nothing was drawn for it - point
    moved, the colour did not. The highlight is an overlay now, made from
    the match the search reported, and the break is inside it.
    """
    path = "/tmp/pty-check-isearch-multiline.txt"
    open(path, "w").write("alpha\nbeta\ngamma\n")
    # row 0 is the "alpha" half of the match; row 1 is "beta". Both must
    # carry a face the plain screen does not.
    searched = drive([C_s, b"alpha", b"\n", b"beta"], path, settle=2.0)
    plain = drive([], path)
    if not ((row_attrs(searched, 0) - row_attrs(plain, 0))
            and (row_attrs(searched, 1) - row_attrs(plain, 1))):
        return ["a search for a string with a line break in it draws no "
                "match: `alpha\\nbeta' spans two rows and its highlight has "
                "to be one overlay over both"]
    return []


def check_isearch_scroll():
    """Scrolling an isearch keeps the current match's face distinct.

    The renderer anchors each row's buffer position at the line point is
    on; it used to anchor at the window's *top* row, which is the same
    thing only while nothing has scrolled.  After a page, the current
    match's absolute position never fell inside its own row's
    window-relative range, so the match at point lost its `isearch' face
    and came out in the others' `lazy-highlight' instead: the cursor
    still moved (the search itself was fine), the colour stopped.  The
    check applies regardless of the palette, like `isearch-highlight':
    however deep the search has scrolled, some draw of the match text
    must carry a face attribute different from the others'.
    """
    import re as _re
    path = "/tmp/pty-check-isearch-scroll.txt"
    open(path, "w").write("\n".join("line %02d alpha" % i
                                    for i in range(1, 42)) + "\n")
    # A settle of a second is not enough for the editor to have opened the
    # file and be reading keys: the C-s goes to a program that is not
    # listening yet, no search starts at all, and the check then reports
    # the match as unhighlighted when nothing ever searched for it.
    out = drive([C_s, b"alpha"] + [C_s] * 39, path, settle=2.0)
    tail = out.rsplit("\x1b[2J", 1)[-1]
    # the face attributes active when the search string's text came out:
    # the echo-area prompt "ISearch: alpha" is drawn with no attribute,
    # so the (non-empty) attributes here are the matches' faces only.
    alpha_sgrs = set()
    sgr = set()
    row = 0
    for chunk in _re.split(r"(\x1b\[[0-9;]*[A-Za-z]|\x1b\(B|\r|\n)", tail):
        if not chunk or chunk in ("\r", "\n"):
            # CR only resets the column; LF advances the row, as
            # `screen_of' does. Without this every row after the first was
            # attributed to row 0 and `isearch-multiline` read row 1 as
            # unhighlighted while the terminal state had it highlighted.
            if chunk == "\n":
                row += 1
            continue
        if chunk.startswith("\x1b["):
            mm = _re.match(r"\x1b\[([0-9;]*)([A-Za-z])", chunk)
            if mm and mm.group(2) == "m":
                sgr = set(mm.group(1).split(";"))
            continue
        if "alpha" in chunk and sgr:
            alpha_sgrs.add(tuple(sorted(sgr)))
    if len(alpha_sgrs) < 2:
        return ["after scrolling, every draw of the match text carries the "
                "same attribute (%r) - the current match has lost its "
                "`isearch' face" % (sorted(alpha_sgrs),)]
    return []


def check_isearch_highlight_row():
    """A match is highlighted on its own row, not on the window's first.

    `highlight-matches' is handed a row *within the window* and adds
    `window-top' to it itself, but the callers passed the slice index of
    the row within its own buffer line - so every line's matches were
    drawn on the window's top row.  Two things went wrong at once, and
    the check is on both: the highlight landed on a row whose text is
    something else (`inappropriate places'), and it was written *over*
    that row, so the window's first line stopped reading as the file
    does.  The second line's own match lost its face entirely, since the
    first line had nothing there to mark.
    """
    import re as _re
    path = "/tmp/pty-check-isearch-row.txt"
    open(path, "w").write("xxx apple yyy apple zzz\nsecond apple line here\n")
    out = drive([C_s, b"apple"], path, settle=2.0)
    problems = []
    # The first line must still read as the file has it.
    if "xxx apple yyy apple zzz" not in screen_of(out):
        problems.append("the window's first line is not drawn as the file "
                        "has it - a match from another line was written "
                        "over it")
    # The second line's match must carry a face of its own. Partial
    # redraws draw the lazy highlight one changed glyph at a time, so
    # compare the attributes active on row 1 against the plain file.
    plain = drive([], path, settle=2.0)
    if not (row_attrs(out, 1) - row_attrs(plain, 1)):
        problems.append("the match on the window's second line carries no "
                        "face - it was drawn on the first line instead")
    return problems


def check_quit_after_prefix():
    """C-x C-g quits, and the editor is still running afterwards.

    GNU Emacs's `read_key_sequence` throws away a prefix that leads
    nowhere and looks the last event up by itself, so `C-x C-g` runs
    `keyboard-quit`.  This tree reported "C-x C-g is undefined" instead,
    and because C-g arrives as SIGINT the `quit-flag` that
    `keyboard-quit` clears was left set - the next read raised `quit`
    and the terminal editor exited.  Measured at a pty: a backtrace and
    a dead editor.
    """
    path = "/tmp/pty-check-quit-prefix.txt"
    open(path, "w").write("alpha\n")
    # "Quit" is *waited for* rather than read off the silence after the
    # key (this check failed once in a battery that way). The wait's
    # success is what is asserted, so the failure test is the marker's
    # absence, not the marker's text - `WAIT` appends
    # `[[harness: gave up waiting for ...]]` to the screen it gives up
    # on, and `"Quit" in screen` would then pass on the marker alone.
    #
    # A first version also waited for the prefix echo `C-x`, which was
    # wrong: this editor does not echo a lone prefix on a terminal, so
    # that wait always timed out.
    screen, exited = drive([C_x, b"\x07", WAIT(b"Quit")], path, report_exit=True)
    if exited:
        return ["C-x C-g killed the editor"]
    if "gave up waiting" in screen:
        return ["C-x C-g did not report Quit (screen %r)" % screen[-200:]]
    if "undefined" in screen:
        return ["C-x C-g was reported undefined instead of quitting"]
    return []


def check_isearch_quit():
    """A control key isearch does not use ends the search and runs.

    `C-s C-s C-x C-c' must quit the editor: GNU Emacs's isearch exits on
    a control character it has no use for (`isearch-other-control-char'
    does `isearch-exit', then the key runs as a command).  It used to
    eat the `C-x' - the search ended, the editorial's rule being to drop
    the key - and the following `C-c' came out as an undefined key.
    """
    path = "/tmp/pty-check-isearch-quit.txt"
    open(path, "w").write("alpha alpha\n")
    screen, exited = drive([C_s, WAIT(b"I-search"), C_s, C_x + C_c, EXITED],
                           path, report_exit=True)
    if not exited:
        return ["after C-s C-s C-x C-c the editor is still running (the "
                "search ate the C-x)"]
    if "undefined key" in screen:
        return ["C-x C-c after isearch reported an undefined key"]
    return []


_HEIGHT = 24   # every editor the checks drive is a 24-row pty


def screen_of(out, width=80):
    """The newest full repaint, as plain text with the rows on separate lines.

    The renderer forces a complete repaint (`clearok!'), so the text after
    the last erase is the current screen. This is an approximation of a
    terminal rather than an emulator - it reads the cursor-addressing and
    erase sequences the editor actually emits and ignores the rest - which
    is enough for "is this text on the screen", and is honest about being
    no more than that.

    The addressing has to include the *relative* moves (`ESC [ n B` and
    friends), because ncurses emits those whenever it can - a row drawn
    just below the last one is a `ESC [ B`, not an absolute address - and
    a reader that only understood absolute addressing would drift a row and
    lose the mode line.

    **Every sequence ncurses actually uses has to be modelled, and the
    ones it took three tries to find were `ESC [ n d` (VPA, which moves
    the row and leaves the *column*), `ESC [ n G` (CHA, which moves the
    column), a bare `\r` (which returns to column 0) and a bare
    backspace (which moves left one). A reader that treated `d` like `H`
    or skipped `\r` without resetting the column put the text at the
    wrong place and *looked* like a corrupted screen - which is exactly
    how it was read for an afternoon: the renderer was right and the
    reader was wrong. When this reader disagrees with the editor, check
    which sequences the stream actually contains before believing it.
    """
    import re
    tail = out.rsplit("\x1b[2J", 1)[-1]
    rows, row, col = {}, 0, 0

    def blank(r):
        rows.pop(r, None)

    def scroll_up(n, top=0, bottom=_HEIGHT - 1):
        # SU, or DL with the cursor at TOP: the lines move up and blank
        # lines appear at the bottom of the region.
        for r in range(top, bottom - n + 1):
            if r + n in rows:
                rows[r] = rows[r + n]
            else:
                rows.pop(r, None)
        for r in range(bottom - n + 1, bottom + 1):
            blank(r)

    def scroll_down(n, top=0, bottom=_HEIGHT - 1):
        # SD, or IL: the lines move down and blank lines appear at TOP.
        for r in range(bottom, top + n - 1, -1):
            if r - n in rows:
                rows[r] = rows[r - n]
            else:
                rows.pop(r, None)
        for r in range(top, top + n):
            blank(r)

    scroll_region = [0, _HEIGHT - 1]
    for chunk in re.split(r"(\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)"
                          r"|\x1b\[[0-9;?]*[A-Za-z]|\x1b\(B|\r|\n|\x08|\t)", tail):
        if not chunk:
            continue
        if chunk == "\r":
            # **CR returns to the start of the row.** Skipping it without
            # resetting the column put every line drawn after a `\r` at
            # the column the previous one ended at.
            col = 0
            continue
        if chunk == "\n":
            row += 1
            continue
        if chunk == "\t":
            # **HT is a cursor move, not a character.** `cmgoto` picks a
            # tab when it is cheaper than stepping right (`cm_tab`, and
            # `calccost` prices it), and the terminal moves to the next
            # multiple of 8 without printing anything. Written into the
            # grid as text it put a literal tab in front of whatever was
            # drawn next.
            col = (col // 8 + 1) * 8
            continue
        if chunk == "\x08":
            # **BS.** ncurses moves left one cell with a bare backspace
            # whenever that is cheaper than an address - `ESC [ 2 d BS 2`
            # puts a `2` one column left of where the cursor was - and a
            # reader that wrote it into the grid shifted the rest of the
            # row by one, which is what turned a correct page-up into
            # "2ne 2".
            col = max(0, col - 1)
            continue
        if chunk.startswith("\x1b"):
            m = re.match(r"\x1b\[([0-9;]*)([A-Za-z])", chunk)
            if not m:
                continue
            nums = [int(x) for x in m.group(1).split(";") if x.isdigit()]
            cmd, n = m.group(2), (nums[0] if nums else 1)
            if cmd == "H":
                row = (nums[0] if nums else 1) - 1
                col = (nums[1] if len(nums) > 1 else 1) - 1
            elif cmd == "d":
                # **VPA moves the row and leaves the column alone.** It was
                # read as `H` here, so `ESC [ 3 d` reset the column to 0
                # and the text after it landed at the start of the row -
                # "line 23" came out as "23", and with a backspace in
                # front of it as "2ne 2".
                row = (nums[0] if nums else 1) - 1
            elif cmd == "A":
                row -= n
            elif cmd == "B":
                row += n
            elif cmd == "C":
                col += n
            elif cmd == "D":
                col -= n
            elif cmd == "K":
                # erase to the end of the line
                for c in [c for c in rows.get(row, {}) if c >= col]:
                    del rows[row][c]
            elif cmd == "J":
                # **ED is a range, not "clear the screen".** `ESC [ J`
                # (which ncurses writes as `ESC [ 0 J`) erases from the
                # cursor *down*; treating it as "erase everything" wiped
                # every row above, which is how a line of text that the
                # terminal was showing read as never drawn.
                if not nums or nums[0] == 0:
                    for r in sorted([r for r in rows if r > row]):
                        del rows[r]
                    for c in [c for c in rows.get(row, {}) if c >= col]:
                        del rows[row][c]
                elif nums[0] == 1:
                    for r in sorted([r for r in rows if r < row]):
                        del rows[r]
                    for c in [c for c in rows.get(row, {}) if c <= col]:
                        del rows[row][c]
                else:
                    rows = {}
            elif cmd == "r":
                # **DECSTBM.** ncurses sets a scroll region and then
                # scrolls inside it with `S`/`T` - which is how a window
                # that changes height is redrawn without moving every
                # line - and a reader with no region model drew nothing
                # for the scrolled rows, so the main window's mode line
                # vanished when a completions window opened.
                scroll_region[0] = (nums[0] if nums else 1) - 1
                scroll_region[1] = ((nums[1] if len(nums) > 1 else _HEIGHT)
                                    - 1)
            elif cmd == "S":
                scroll_up(n, scroll_region[0], scroll_region[1])
            elif cmd == "T":
                scroll_down(n, scroll_region[0], scroll_region[1])
            elif cmd == "L":
                scroll_down(n, row, scroll_region[1])
            elif cmd == "M":
                scroll_up(n, row, scroll_region[1])
            elif cmd == "G":
                # **CHA, horizontal position.** ncurses reaches a column
                # with this whenever it is cheaper than a full address -
                # `ESC [ 6 G` before writing at column 5 - and a reader
                # that did not model it wrote the next run at whatever
                # column the last one ended at, which is how "line 21"
                # came out as "21" and a page-up read as corruption.
                col = n - 1
            elif cmd == "X":
                # ECH, erase N characters from here
                for c in range(col, col + n):
                    rows.get(row, {}).pop(c, None)
            elif cmd == "P":
                # DCH, delete N characters here and shift the rest left
                line = rows.get(row, {})
                rest = {c: ch for c, ch in line.items() if c >= col + n}
                rows[row] = {c: ch for c, ch in line.items() if c < col}
                for c, ch in rest.items():
                    rows[row][c - n] = ch
            continue
        for ch in chunk:
            # **Autowrap, and it is LAZY.** `cmplus` (`cm.h`) counts the
            # cells it wrote and lets the terminal wrap at the frame's
            # edge - so a run that crosses column WIDTH continues on the
            # next row with no escape of its own. But a terminal writes
            # the last column and *then* arms the wrap: the cursor stays
            # in the last column until another character is written. A
            # reader that wrapped eagerly put a full-width mode line on
            # the row below, which read as "the mode line is not on the
            # screen at all".
            if col >= width:
                col = 0
                row += 1
            rows.setdefault(row, {})[col] = ch
            col += 1
    if not rows:
        return ""
    return "\n".join(
        "".join(rows.get(r, {}).get(c, " ") for c in range(width))
        for r in range(max(rows) + 1))


def row_attrs(out, want_row=0):
    """The attributes in effect on one row of the newest repaint.

    `screen_of' throws the attributes away, and the whole screen's set of
    them is too coarse for "is this match highlighted": the echo area
    carries the search prompt, so *any* search adds an escape somewhere and
    a screen-wide comparison would call that a highlight. This keeps the
    attributes that belong to one row - the text row, for a search - by
    walking the same cursor addressing `screen_of' does.

    What is *in effect* and not what was *emitted*: a terminal keeps its
    drawing state across rows, so a face that covers two rows is set once,
    on the first, and the second inherits it with no escape of its own.
    That is exactly the case a match with a line break in it makes, and a
    reader of escapes-sent would call the second row unhighlighted.
    """
    import re
    tail = out.rsplit("\x1b[2J", 1)[-1]
    active, row, col = frozenset(), 0, 0
    row_active = {}
    for chunk in re.split(r"(\x1b\[[0-9;]*[A-Za-z]|\x1b\(B|\r|\n|\x08)", tail):
        if not chunk:
            continue
        if chunk == "\r":
            col = 0
            continue
        if chunk == "\n":
            row += 1
            continue
        if chunk == "\t":
            # **HT is a cursor move, not a character.** `cmgoto` picks a
            # tab when it is cheaper than stepping right (`cm_tab`, and
            # `calccost` prices it), and the terminal moves to the next
            # multiple of 8 without printing anything. Written into the
            # grid as text it put a literal tab in front of whatever was
            # drawn next.
            col = (col // 8 + 1) * 8
            continue
        if chunk == "\x08":
            # **BS.** ncurses moves left one cell with a bare backspace
            # whenever that is cheaper than an address - `ESC [ 2 d BS 2`
            # puts a `2` one column left of where the cursor was - and a
            # reader that wrote it into the grid shifted the rest of the
            # row by one, which is what turned a correct page-up into
            # "2ne 2".
            col = max(0, col - 1)
            continue
        if chunk.startswith("\x1b"):
            m = re.match(r"\x1b\[([0-9;]*)([A-Za-z])", chunk)
            if not m:
                continue
            nums = [int(x) for x in m.group(1).split(";") if x.isdigit()]
            cmd, n = m.group(2), (nums[0] if nums else 1)
            if cmd == "H":
                row = (nums[0] if nums else 1) - 1
                col = (nums[1] if len(nums) > 1 else 1) - 1
            elif cmd == "d":
                # **VPA moves the row and leaves the column alone.** It was
                # read as `H` here, so `ESC [ 3 d` reset the column to 0
                # and the text after it landed at the start of the row -
                # "line 23" came out as "23", and with a backspace in
                # front of it as "2ne 2".
                row = (nums[0] if nums else 1) - 1
            elif cmd == "A":
                row -= n
            elif cmd == "B":
                row += n
            elif cmd == "C":
                col += n
            elif cmd == "D":
                col -= n
            elif cmd == "m":
                # `ESC [ m' is `ESC [ 0 m': everything off
                active = (frozenset() if not nums or 0 in nums
                          else active | {chunk})
            continue
        col += len(chunk)
        row_active[row] = row_active.get(row, frozenset()) | active
    return row_active.get(want_row, frozenset())


def check_completions():
    """`?' in a completing minibuffer opens a *Completions* window.

    GNU Emacs lists the candidates in a `*Completions*' buffer shown in
    another window. Two things are asserted and the second is the one that
    matters: the window appears with the candidates in it, *and* what was
    typed is still in the prompt afterwards - showing a window while the
    minibuffer is being read must not take point out of it, which is why
    this is `display-buffer' and not `pop-to-buffer'.
    """
    directory = "/tmp/pty-check-completions"
    os.makedirs(directory, exist_ok=True)
    for name in ("alpha.txt", "beta.txt"):
        open(os.path.join(directory, name), "w").write("x\n")
    path = os.path.join(directory, "alpha.txt")
    typed = directory + "/"
    screen = screen_of(drive([C_x + C_f, C_a, C_k, typed.encode(), b"?"],
                             path))
    problems = []
    # A second mode line is a second window: that is how the check knows the
    # completions window opened rather than the candidates going somewhere
    # else. (The buffer's name is in that mode line as `*Completions*' -
    # the format's `%12b' is a floor, not a ceiling: a longer name shows
    # in full, as a terminal Emacs 31 confirms.)
    mode_lines = [r for r in screen.split("\n") if MODE_LINE_RE.search(r)]
    if len(mode_lines) != 2:
        problems.append("after `?' there are %d windows, expected 2"
                        % len(mode_lines))
    for name in ("alpha.txt", "beta.txt"):
        if name not in screen:
            problems.append("the candidate %s is not listed" % name)
    # The list shows the *names*, as Emacs's does - the directory is in
    # the prompt already. Only the prompt line may carry it.
    rows_with_dir = [r for r in screen.split("\n")
                     if directory in r and "Find file:" not in r]
    if rows_with_dir:
        problems.append("the candidates are listed with their directory: %r"
                        % rows_with_dir[0].strip())
    if ("Find file: " + typed) not in screen:
        problems.append("the prompt no longer has what was typed, so point "
                        "left the minibuffer")
    # ...and choosing one puts the directory back: M-<down> onto the first
    # candidate, then RET, visits it - the file's text is on the screen.
    screen = screen_of(drive([C_x + C_f, C_a, C_k, typed.encode(), b"?",
                              M_DOWN, RET], path))
    if "x" not in screen.split("\n")[0]:
        problems.append("choosing a listed name did not visit the file in "
                        "the prompt's directory")

    # TAB, in the same minibuffer but with the prompt cleared: the text is
    # completed as far as it can be. The candidate is picked for being the
    # only thing starting with "alp", so a *sole* completion is what is
    # being asked for - which is the branch a `?` never reaches.
    screen = screen_of(drive([C_x + C_f, C_a, C_k, b"alp", b"\t"], path))
    if "Find file: alpha.txt" not in screen:
        problems.append("TAB did not complete the name: expected the prompt "
                        "to hold `alpha.txt'")
    return problems


def check_quit_after_completion():
    """A completing `C-x C-f` followed by `C-x C-c` quits without asking.

    Real Emacs asks to save the buffers that are worth saving - the
    modified ones that visit a file (`save-some-buffers' iterating
    `files--buffers-needing-to-be-saved').  The minibuffer's own buffer
    and `*Completions*' are modified and visit nothing, so after `C-x C-f`
    with the completions window up, `C-x C-c` must go straight out - not
    ask whether to save the help buffer, as it did when save-some-buffers
    asked about whatever buffer happened to be current.
    """
    directory = "/tmp/pty-check-quit-completions"
    os.makedirs(directory, exist_ok=True)
    for name in ("alpha.txt", "beta.txt"):
        open(os.path.join(directory, name), "w").write("x\n")
    path = os.path.join(directory, "alpha.txt")
    screen, exited = drive([C_x + C_f, WAIT(b"Find file: "),
                            (directory.rstrip("/") + "/").encode(),
                            b"?", WAIT(b"possible completions"),
                            C_x + C_c, EXITED],
                           path, report_exit=True)
    problems = []
    if not exited:
        problems.append("C-x C-c after completing did not quit the editor")
    for bad in ("Save buffer", "Save file", "exit anyway"):
        if bad in screen:
            problems.append("quitting after completing asked about saving "
                            "(%s)" % bad)
    return problems


def check_completion_tab_tab():
    """TAB TAB with nothing typed after the directory brings up the list.

    GNU Emacs: `C-x C-f` TAB on the bare directory says "Complete, but
    not unique" - the directory is already a valid completion - and a
    second TAB says it again *and* opens the completions list.
    `completion--do-completion' knows the key was pressed twice by
    comparing `this-command' and `last-command' in its exact-match
    branch.  Here the first TAB must not open the window, and the second
    must.
    """
    directory = "/tmp/pty-check-completion-tab-tab"
    os.makedirs(directory, exist_ok=True)
    for name in ("alpha.txt", "beta.txt"):
        open(os.path.join(directory, name), "w").write("x\n")
    path = os.path.join(directory, "alpha.txt")

    def mode_lines(screen):
        return [r for r in screen.split("\n") if MODE_LINE_RE.search(r)]

    # First TAB: the directory is already a valid completion, so the
    # message appears and no window opens.
    screen = screen_of(drive([C_x + C_f, b"\t"], path))
    if "Complete, but not unique" not in screen:
        problems = ["first TAB did not say Complete, but not unique"]
        return problems
    if len(mode_lines(screen)) != 1:
        problems1 = ["first TAB opened the completions window (%d mode "
                     "lines)" % len(mode_lines(screen))]
    else:
        problems1 = []

    # Second TAB: the same key as the previous command, so the list comes
    # up beside the message.
    screen = screen_of(drive([C_x + C_f, b"\t", b"\t"], path))
    problems = problems1[:]
    if len(mode_lines(screen)) != 2:
        problems.append("second TAB did not open the completions window "
                        "(%d mode lines)" % len(mode_lines(screen)))
    for name in ("alpha.txt", "beta.txt"):
        if name not in screen:
            problems.append("the candidate %s is not listed" % name)
    if "Complete, but not unique" not in screen:
        problems.append("second TAB lost the Complete, but not unique "
                        "message")
    return problems


def check_completion_choose():
    """RET in the completions window opens the chosen file.

    GNU Emacs binds RET in `*Completions*` to `choose-completion`
    (`simple.el:10117`): the candidate at point is inserted into the
    minibuffer that asked and, for a file name that is not a directory,
    the minibuffer exits. `choose-completion-string` calls
    `quit-window` first, whose `quit-restore` parameter deletes the
    list's window and selects the minibuffer again, so `read-file-name`
    returns and `find-file` visits the file. The old port bound RET to
    `minibuffer-completion-exit`, which completed the name in place and
    left the prompt and the list up; Chris saw the cursor land in a
    regular buffer with the minibuffer still on screen.
    """
    directory = "/tmp/pty-check-completion-choose"
    os.makedirs(directory, exist_ok=True)
    for name, text in (("alpha.txt", "ALPHA-CONTENT\n"),
                       ("beta.txt", "BETA-CONTENT\n")):
        open(os.path.join(directory, name), "w").write(text)
    start = "/tmp/pty-check-completion-choose-start.txt"
    open(start, "w").write("START-CONTENT\n")
    typed = directory + "/"
    C_n = b"\x0e"

    def mode_lines(screen):
        return [r for r in screen.split("\n") if MODE_LINE_RE.search(r)]

    # TAB TAB lists both names; C-x o twice moves from the minibuffer to
    # the file window and then to the completions window; C-n walks down
    # the two help lines, the blank and the heading to the candidates;
    # RET chooses the first one, alpha.txt.
    screen = screen_of(drive([C_x + C_f, C_a, C_k, typed.encode(),
                              b"\t", b"\t",
                              C_x + b"o", C_x + b"o",
                              C_n, C_n, C_n, C_n, RET], start))
    ml = mode_lines(screen)
    problems = []
    if len(ml) != 1:
        problems.append("the list's window outlived the choice (%d mode "
                        "lines, expected 1)" % len(ml))
    if "Find file:" in screen:
        problems.append("the minibuffer is still reading after RET")
    # **Which candidate is first is this tree's business, not the
    # check's**: the list comes in `readdir` order where Emacs sorts it
    # (`completions-sort`, a named departure of the completion pass).
    # What RET must do is open the file whose name the mode line now
    # carries, and no other - so the check reads the name off the mode
    # line and demands that file's content.
    chosen = [n for n in ("alpha.txt", "beta.txt") if n in " ".join(ml)]
    if len(chosen) != 1:
        problems.append("the mode line does not name exactly one of the "
                        "two candidates: %r" % (ml,))
    else:
        own = "ALPHA-CONTENT" if chosen[0] == "alpha.txt" else "BETA-CONTENT"
        other = "BETA-CONTENT" if chosen[0] == "alpha.txt" else "ALPHA-CONTENT"
        if own not in screen:
            problems.append("%s's text is not on screen" % chosen[0])
        if other in screen:
            problems.append("the other candidate's text is on screen too")
    if "START-CONTENT" in screen:
        problems.append("the original file is still showing")
    return problems


def check_completion_columns():
    """Ask for the completion list and get it in *columns*.

    GNU Emacs sizes the completions window's layout to the window:
    `completion--insert-strings' fits as many `LENGTH + 2' columns into
    the width as it can (halved against the candidate count so no column
    has fewer than two candidates), and `completion--insert-horizontal'
    writes the candidates into them row by row.  Here eight six-character
    names in an 80-column window make four columns and two rows, so a
    row of the list carries four names where the old one-per-line layout
    carried one.
    """
    directory = "/tmp/pty-check-completion-columns"
    os.makedirs(directory, exist_ok=True)
    names = ["a%d.txt" % i for i in range(1, 9)]
    for name in names:
        open(os.path.join(directory, name), "w").write("x\n")
    path = os.path.join(directory, "a1.txt")
    screen = screen_of(drive([C_x + C_f, C_a, C_k,
                              (directory.rstrip("/") + "/").encode(),
                              b"?"],
                             path))
    problems = []
    # Rows of the list, not the mode lines above them (the file window's
    # mode line carries its own buffer name, which is one of the names).
    counts = [sum(1 for n in names if n in r)
              for r in screen.split("\n")
              if "Find file:" not in r and "--" not in r]
    counts = [c for c in counts if c]
    if not counts:
        problems.append("no candidate rows at all")
    if counts and max(counts) < 2:
        problems.append("no row carries two or more candidates: the list "
                        "is still one column (rows hold %s per row)"
                        % counts)
    if counts and len(counts) >= len(names):
        problems.append("%d rows for %d candidates - every row holds one, "
                        "which is the one-per-line layout"
                        % (len(counts), len(names)))
    return problems


def check_completion_window():
    """The list gets a *fresh* window and that window is sized to fit.

    GNU Emacs's `minibuffer-completion-help' displays *Completions*
    with `display-buffer-below-selected' in place of
    `display-buffer-use-some-window', and `completions--fit-window-to-buffer'
    as its `window-height': the list appears in a new window - never in
    an unrelated one, so a frame that already has two windows grows a
    third and lets it go again when the minibuffer is done - and that
    window is exactly as tall as the list needs (its content plus the
    mode line), not an even share of the frame.
    """
    directory = "/tmp/pty-check-completion-window"
    os.makedirs(directory, exist_ok=True)
    for name in ("a1.txt", "a2.txt"):
        open(os.path.join(directory, name), "w").write("x\n")
    path = os.path.join(directory, "a1.txt")
    typed = directory + "/"
    mode = lambda s: [r for r in s.split("\n") if MODE_LINE_RE.search(r)]
    problems = []

    # Fitted height: the list's whole content (two help lines, a blank,
    # the heading, the two candidates) is six text lines, so the
    # completions window is seven rows - not the twelve an even split
    # of a 24-row frame gives it.
    screen = screen_of(drive([C_x + C_f, C_a, C_k, typed.encode(), b"?"], path))
    ml = mode(screen)
    if len(ml) != 2:
        problems.append("no completions window (mode lines: %d)" % len(ml))
    else:
        rows = screen.split("\n")
        gap = rows.index(ml[1]) - rows.index(ml[0]) - 1
        if gap != 6:
            problems.append("completions window is %d text rows, expected 6 "
                            "- it should be fitted to the list, not given "
                            "an even share of the frame" % gap)

    # A fresh window: a frame that already has two windows grows a third
    # for the list rather than taking the second one, and the second one
    # still shows the file.
    screen = screen_of(drive([C_x + b"2", C_x + C_f, C_a, C_k, typed.encode(),
                              b"?"], path))
    ml = mode(screen)
    if len(ml) != 3:
        problems.append("with two windows the list did not get a third of "
                        "its own (mode lines: %d)" % len(ml))
    # two of the three mode lines name the file (the frame's two windows
    # that still show it), and the third names the list
    if sum(1 for r in ml if "a1.txt" in r) != 2:
        problems.append("the list replaced what one of the windows showed "
                        "- the second window should still hold the file")
    if sum(1 for r in ml if "Completions" in r) != 1:
        problems.append("no mode line names the list")

    # C-g takes the list's window away again, leaving the two it started with.
    screen = screen_of(drive([C_x + b"2", C_x + C_f, C_a, C_k, typed.encode(),
                              b"?", C_g], path))
    ml = mode(screen)
    if len(ml) != 2:
        problems.append("C-g left the list's window behind (%d mode lines, "
                        "expected 2)" % len(ml))

    # Full width in a side-by-side frame: with C-x 3 the two windows are
    # left and right, and the list still gets a full-width window of its
    # own at the bottom - the pair of windows above keep their `|'
    # border, but no candidate row carries one.
    screen = screen_of(drive([C_x + b"3", C_x + C_f, C_a, C_k, typed.encode(),
                              b"?"], path))
    rows = screen.split("\n")
    cand = [r for r in rows if ("a1.txt" in r or "a2.txt" in r)
            and "--" not in r and "Find" not in r]
    if not cand:
        problems.append("no list in the side-by-side frame")
    elif any("|" in r for r in cand):
        problems.append("the list is split into one of the halves: a "
                        "candidate row carries the vertical border, so the "
                        "window is not full width at the bottom")
    if not any("|" in r for r in rows if MODE_LINE_RE.search(r)):
        problems.append("the side-by-side windows above lost their border")
    return problems


def check_completion_width():
    """The column count tracks the terminal width.

    The layout is the *algorithm*, read from the window it is going into
    on every fill (`completion--insert-strings' measures it) - not a
    fixed result, and not a hard-coded three columns.  The same twelve
    twenty-character names make three columns in an 80-column frame and
    seven in one 160 columns wide - measured on Emacs 31.1, whose
    candidate list is the twelve files **plus `../` and `./`**
    (`file-name-all-completions` with an empty name includes them; the
    old six-column expectation was this tree's own table hiding them).
    """
    directory = "/tmp/pty-check-completion-width"
    os.makedirs(directory, exist_ok=True)
    names = [("a" * 18) + ("%02d" % i) for i in range(1, 13)]
    for name in names:
        open(os.path.join(directory, name), "w").write("x\n")
    path = os.path.join(directory, names[0])
    typed = directory + "/"

    def first_row(keys, width):
        screen = screen_of(drive(keys, path, settle=1.5), width=width)
        for r in screen.split("\n"):
            if "--" not in r and ":" not in r and "Find" not in r:
                n = sum(1 for x in names if x in r)
                if n:
                    return n
        return 0

    problems = []
    w80 = first_row([C_x + C_f, C_a, C_k, typed.encode(), b"?"], 80)
    w160 = first_row([("resize", 24, 160), C_x + C_f, C_a, C_k,
                      typed.encode(), b"?"], 160)
    if w80 != 3:
        problems.append("an 80-column terminal shows %d of the twelve "
                        "candidates per row, expected 3" % w80)
    if w160 != 7:
        problems.append("a 160-column terminal shows %d of the candidates "
                        "per row, expected 7 (Emacs 31.1's answer for the "
                        "same directory: 14 candidates, ../ and ./ among "
                        "them) - the column count did not track the "
                        "terminal" % w160)
    return problems


def check_completion_resize():
    """Resizing while the list is up leaves the frame in working order.

    GNU Emacs re-tiles the frame's windows to the new size and every
    window keeps the rectangle that re-tile gives it - an internal
    window left with the size it was made with made `C-g' reclaim the
    list's space into the *wrong* window after a resize, shoving the
    window above off the top of the screen (and shrinking the terminal
    past it crashed).  After this fix the list is the bottom-most window
    again after a resize + C-g + resize cycle, and shrinking the
    terminal while the list is up is harmless.
    """
    directory = "/tmp/pty-check-completion-resize"
    os.makedirs(directory, exist_ok=True)
    for i in range(1, 9):
        open(os.path.join(directory, "a%d.txt" % i), "w").write("x\n")
    path = os.path.join(directory, "a1.txt")
    typed = directory + "/"
    mode = lambda s: [r for r in s.split("\n") if MODE_LINE_RE.search(r)]
    problems = []

    # Two windows, the list up, the terminal grown, C-g, and the list
    # again: it must be the bottom-most window on a frame whose two
    # file windows fill everything above it.
    # **WIDTH is the frame's, not the default 80.** A resize really does
    # resize the frame now, and a screen emulator still modelling 80
    # columns wraps every row of a 160-column frame - which reads as the
    # windows being in the wrong place when the frame is right.
    screen = screen_of(drive([C_x + b"2", C_x + C_f, C_a, C_k, typed.encode(),
                              b"?", ("resize", 40, 160), C_g,
                              C_x + C_f, C_a, C_k, typed.encode(), b"?"],
                             path, settle=1.5),
                       width=160)
    rows = screen.split("\n")
    ml = mode(screen)
    if len(ml) != 3:
        problems.append("after resize + C-g + re-entry there are %d mode "
                        "lines, expected 3 (the C-g did not reclaim the "
                        "space, or the list is gone)" % len(ml))
    else:
        order = [i for i, r in enumerate(rows) if MODE_LINE_RE.search(r)]
        if not (order[0] < order[1] < order[2]):
            problems.append("the windows are not stacked top to bottom")
        if "Completions" not in ml[2]:
            problems.append("the list is not the bottom window")
        if order[2] != len(rows) - 2:
            problems.append("the list's mode line is not immediately above "
                            "the prompt - space was not reclaimed on C-g")

    # The crash (reported with exactly these keys): start big, open the
    # list with TAB TAB, and shrink the terminal while it is up.
    screen = screen_of(drive([("resize", 60, 240), C_x + C_f, b"\t", b"\t",
                              ("resize", 22, 90)], path, settle=1.6),
                       width=90)
    rows = screen.split("\n")
    ml = mode(screen)
    if len(ml) != 2:
        problems.append("shrinking the terminal under the list lost a "
                        "window (mode lines: %d)" % len(ml))
    else:
        if "Completions" not in ml[1]:
            problems.append("after the shrink the list is not the bottom "
                            "window")
        if rows.index(ml[1]) != len(rows) - 2:
            problems.append("the list's mode line is not above the prompt "
                            "after the shrink")
    return problems


def check_completion_ui():
    """The parts of completion that are about how it looks and what keys do.

    Four things GNU Emacs does that are easy to miss because none of them
    changes what a function returns:

      * a message shown while the minibuffer is being read is enclosed in
        `[...]' with a space in front (`minibuffer-message');
      * it goes away on its own after `minibuffer-message-timeout';
      * C-g closes the completions window as well as the minibuffer, and so
        does leaving the minibuffer any other way (`minibuffer-exit-hook');
      * `M-<down>' moves through the candidates and RET then takes the one
        it moved to.

    Each of these was driven and seen to fail before it was made to pass.
    """
    directory = "/tmp/pty-check-completion-ui"
    os.makedirs(directory, exist_ok=True)
    for name in ("apple.txt", "apricot.txt"):
        open(os.path.join(directory, name), "w").write("FRUIT\n")
    path = os.path.join(directory, "apple.txt")
    problems = []
    find = [C_x + C_f, C_a, C_k]

    # A message is bracketed, and it is still there a moment later - while
    # the minibuffer is being read, which is when it is a
    # `minibuffer-message' rather than a plain echo-area message.
    screen = screen_of(drive(find + [b"zz", b"\t"], path, settle=1.5))
    if "Find file: zz [No match]" not in screen:
        problems.append("the no-match message is not ` [No match]' after the "
                        "prompt, so it is not going through "
                        "`minibuffer-message'")

    # ...and gone once `minibuffer-message-timeout' (two seconds) has
    # passed with nothing typed. **The wait is an explicit `sleep` key,
    # not a large `gap`**: `gap` is the *pacing* between keys, and a
    # check that leans on it for a semantic wait breaks the day the
    # harness stops settling after the last key - which is exactly what
    # happened here. `sleep` does not drain, so the timeout's redraw is
    # still queued and the final quiet wait collects it.
    screen = screen_of(drive(find + [b"zz", b"\t", ("sleep", 3.0)], path))
    if "[No match]" in screen:
        problems.append("the message is still there three seconds later, so "
                        "it does not time out")

    # The completions window is open before C-g is pressed: without this
    # the two checks below would pass on a window that never opened.
    screen = screen_of(drive(find + [b"ap", b"\t"], path))
    mode_lines = [r for r in screen.split("\n") if MODE_LINE_RE.search(r)]
    if len(mode_lines) != 2:
        problems.append("TAB did not open a completions window at all: %d "
                        "windows, expected 2" % len(mode_lines))

    # C-g leaves the minibuffer *and* takes the completions window with it.
    # The C-g waits for the list itself: sent straight after TAB it is a
    # race (C-g arriving while the window is still being drawn), which is
    # the battery's documented between-key flake - this check was it.
    #
    # **And the list being drawn is not yet the read.** The redisplay that
    # puts it up happens at the end of the TAB command; the command loop
    # then reads again. A C-g landing in that few-millisecond window is not
    # a key to the minibuffer - it is a pending quit that
    # `read_key_sequence_vs` raises, and the minibuffer's own command loop
    # catches it, reports `[Quit]` in the prompt, and keeps reading. That
    # is Emacs's behaviour for the same timing, not ours: measured against
    # our editor, 0 ms after the text appears leaves the prompt up with
    # `[Quit]`, 5 ms aborts it. The sleep is the wait for the command to
    # finish; a `WAIT` cannot see it, because nothing is drawn. It is 0.3 s
    # rather than 5 ms because the redisplay that draws the list finishes
    # *after* the text matched: under a loaded machine 0.1 s still lost one
    # run in ten (measured 9/10 at 0.1, 10/10 at 0.3 and at 0.6).
    screen = screen_of(drive(find + [b"ap", b"\t",
                                     WAIT(b"possible completions:"),
                                     ("sleep", 0.3), C_g], path))
    mode_lines = [r for r in screen.split("\n") if MODE_LINE_RE.search(r)]
    if len(mode_lines) != 1:
        problems.append("after C-g there are %d windows, expected 1: the "
                        "completions window outlived the minibuffer"
                        % len(mode_lines))
    if "Find file:" in screen:
        problems.append("C-g left the minibuffer on the screen")

    # ...and so does leaving with RET, which is the same hook. RET on its
    # own leaves with *what was typed* - `ap' - because point starts on the
    # heading line rather than on a candidate; it is M-<down> that moves it
    # onto one. (So this RET makes a new file named `ap', which is what Emacs
    # does too.)
    screen = screen_of(drive(find + [b"ap", b"\t",
                                     WAIT(b"possible completions:"), RET], path))
    mode_lines = [r for r in screen.split("\n") if MODE_LINE_RE.search(r)]
    if len(mode_lines) != 1:
        problems.append("after RET there are %d windows, expected 1: the "
                        "completions window outlived the minibuffer"
                        % len(mode_lines))
    if "Find file:" in screen:
        problems.append("RET left the minibuffer on the screen")

    # M-<down> moves point onto a candidate - the first one, from the
    # heading line point starts on - and RET then takes it. A second
    # M-<down> takes the second candidate, and M-<up> comes back.
    def visited_a_file(keys):
        screen = screen_of(drive(find + keys, path))
        if "FRUIT" not in screen:
            return None
        lines = [r for r in screen.split("\n") if MODE_LINE_RE.search(r)]
        return lines[0].strip() if lines else None

    first = visited_a_file([b"ap", b"\t", M_DOWN, RET])
    second = visited_a_file([b"ap", b"\t", M_DOWN, M_DOWN, RET])
    back = visited_a_file([b"ap", b"\t", M_DOWN, M_DOWN, M_UP, RET])
    if first is None or second is None or back is None:
        problems.append("M-<down> then RET did not visit a candidate")
    elif first == second:
        problems.append("the second M-<down> did not move the selection: it "
                        "took the same candidate as the first")
    elif first != back:
        problems.append("M-<up> did not move the selection back")

    # A second TAB on a name that is already the only completion says
    # "Sole completion" - `try-completion' answers `t' there, and `t' is
    # the sole-completion case. It used to say "Complete, but not unique",
    # which is the *other* case: nothing completed, and what is there is a
    # valid completion among others.
    solo = "/tmp/pty-check-completion-ui/only"
    open(solo + ".txt", "w").write("SOLO\n")
    screen = screen_of(drive(find + [b"only", b"\t"], path))
    if "Find file: only.txt" not in screen:
        problems.append("TAB did not complete to the only match")
    screen = screen_of(drive(find + [b"only", b"\t", b"\t"], path))
    if "[Sole completion]" not in screen:
        problems.append("a second TAB on the only completion does not say "
                        "` Sole completion': a name that is already the one "
                        "completion is the sole-completion case")

    # Two TABs show the candidates; and the list carries the two lines that
    # say how to use it, which `completion-setup-function' writes at the top.
    screen = screen_of(drive(find + [b"ap", b"\t", b"\t"], path))
    if "Type M-<down> or M-<up> to move point between completions." not in screen:
        problems.append("the completions buffer has no help line saying how "
                        "to move between the candidates")
    if "2 possible completions:" not in screen:
        problems.append("the completions buffer has no heading line counting "
                        "the candidates")

    # SPC inserts a space in a file name rather than completing a word,
    # which is what `minibuffer-local-filename-completion-map' is for.
    spaced = os.path.join(directory, "two words.txt")
    open(spaced, "w").write("SPACED\n")
    screen = screen_of(drive(find + [spaced.encode(), RET], path))
    if "SPACED" not in screen:
        problems.append("a file name with a space in it cannot be typed: "
                        "SPC completed a word instead of inserting a space")
    return problems


def check_default_directory():
    """`C-x C-f' in a buffer visiting a file whose name was bare.

    The prompt holds the buffer's `default-directory', and a buffer's
    `default-directory' is the directory of the file it visits. A file
    named on the command line without a directory - `emacs build.scm' -
    used to give an *empty* directory, because the directory part of a
    bare name is the empty string, so the prompt read "Find file: " with
    nothing after it. GNU Emacs expands the name first thing in
    `find-file-noselect', and so does this now.
    """
    problems = []
    # a bare name, relative to the editor's directory: REPO/build.scm
    screen = screen_of(drive([C_x + C_f, WAIT(b"Find file: ")], "build.scm"))
    if "Find file: " not in screen:
        problems.append("no `Find file: ' prompt at all")
    else:
        shown = screen.split("Find file: ", 1)[1].split("\n")[0].strip()
        if not shown:
            problems.append("the prompt has no directory in it: a buffer "
                            "visiting a bare file name answered with an "
                            "empty `default-directory'")
        elif not shown.endswith("/"):
            problems.append("the prompt's directory is %r, which is not a "
                            "directory" % shown)

    # ...and the same for a file named with a directory in front of it. The
    # file it visits is a *small* fixture and not this script: the check is
    # about the prompt, and a large buffer takes longer to draw than the
    # harness waits (the renderer was quadratic in the buffer's length
    # before `buffer-text' and `region_cache' landed, and is not now, but
    # the fixture keeps this check independent of that)
    # and not about how fast a redraw is. Measured: this script, 3.3s to the
    # prompt; a small file, 0.3s.
    d = "/tmp/pty-check-dd"
    os.makedirs(d, exist_ok=True)
    open(os.path.join(d, "f.txt"), "w").write("hello\n")
    screen = screen_of(drive([C_x + C_f], os.path.join(d, "f.txt")))
    shown = screen.split("Find file: ", 1)[1].split("\n")[0].strip() if "Find file: " in screen else ""
    if not shown.endswith("pty-check-dd/"):
        problems.append("a file named with a directory in front of it "
                        "prompts with %r, expected its own directory" % shown)
    return problems


def free_port():
    """A port number nothing is listening on, for the editor to take."""
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


def check_back_door():
    """The REPL back door, driven from outside the editor.

    `AGENTS.md' names this gap twice, in as many words: "`tools/pty-check.py'
    does not exercise the back door at all - it points `XDG_CONFIG_HOME' at
    an empty directory, so nothing opens a REPL and a *dead* one cannot fail
    the battery". A "61/61" therefore said nothing about the one interface
    every session here is driven through, and that is how two of its bugs
    survived a green run: a wake that never fired (a fluid captured per
    thread), and - the day it was first used by hand -

        scheme@(guile-user)> (find-file "README.md")
        ;;; socket:9:1: warning: possibly unbound variable `find-file'
        Unbound variable: find-file

    which read as the door being broken when what was broken was the
    *namespace*: the session's module had none of the editor's names. See
    `open-editor-namespace!' in `schemacs/repl.scm'.

    Three things, each of which has been wrong at some point:

      * an expression using the editor's names evaluates at all (the
        namespace the prelude builds) - it would be `Unbound variable'
        without it;
      * it evaluates *in the editor*, answering the editor's own file name
        rather than anything this process knows (the socket, the port, the
        cooperative server reaching the right thread);
      * and Guile's welcome banner is not printed at a client that did not
        start the process (`%inhibit-welcome-message', set where the
        session is started).
    """
    problems = []
    # **THE DOOR IS A UNIX SOCKET NOW, AND ITS NAME IS ITS ADDRESS**, so this
    # check names the editor's door rather than hunting for the port it took:
    # `SCHEMACS_INSTANCE' below is that name. What is left of the old port
    # machinery here is nothing - `free_port' is for the checks that drive a
    # *window*, which is a different socket.
    instance = "pty-check"
    path = "/tmp/pty-check-door.txt"
    open(path, "w").write("back door\n")
    # and a second file, for `se --remote' to open in the *running* editor,
    # with words in it that appear nowhere else so that finding them on
    # screen means the editor drew that file
    remote = "/tmp/pty-check-remote.txt"
    open(remote, "w").write("opened remotely\n")

    # The door is opened by the environment variable, which is the way the
    # entry points have always offered it; `--server' is the launcher's
    # spelling of the same thing.
    #
    # **`SCHEMACS_REPL' IS A FLAG**: what the editor is *called* is
    # `SCHEMACS_INSTANCE''s business, and naming it here is what lets this
    # check ask for that editor by name - in the greeting below, and in
    # `se --remote=NAME' - instead of guessing where it listens. The socket
    # is at `$XDG_RUNTIME_DIR/schemacs/<name>.sock'.
    #
    # `XDG_RUNTIME_DIR' is pointed at a throwaway directory so the socket does
    # not land in the live session's (`/run/user/NNNN'), where a killed editor
    # leaves one behind.
    saved = {k: os.environ.get(k)
             for k in ("SCHEMACS_REPL", "SCHEMACS_INSTANCE", "XDG_RUNTIME_DIR")}
    os.environ["SCHEMACS_REPL"] = "1"
    os.environ["SCHEMACS_INSTANCE"] = instance
    runtime = tempfile.mkdtemp(prefix="schemacs-door-")
    os.environ["XDG_RUNTIME_DIR"] = runtime
    socket_path = "%s/schemacs/%s.sock" % (runtime, instance)

    answer = {}

    def greeting():
        # What the editor says to a client the moment it connects, read
        # raw. **It has to be the *first* connection**: the banner is
        # printed by `run-repl*' only when the session is the outermost
        # one on the editor's REPL stack (`system/repl/repl.scm:158'), so
        # a second client would see none even if nothing suppressed it.
        # The `repl' CLI cannot be asked either - it reads up to the first
        # prompt and throws away whatever came before.
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(30)
        s.connect(socket_path)
        s.settimeout(20)
        buf = b""
        try:
            # up to the prompt, so that "there was no prompt" is a fact
            # about the editor and not about how much one `recv' returned
            while b">" not in buf:
                try:
                    chunk = s.recv(65536)
                except socket.timeout:
                    break
                if not chunk:
                    break
                buf += chunk
        finally:
            s.close()
        return buf.decode("utf-8", "replace")

    def run(argv, timeout):
        # **A timeout is a value here, not an exception.** It used to
        # raise, out of `during()`, out of `drive()`, and out of `main()` -
        # so one stuck client took the *whole battery* down with it and
        # the forty checks after it never ran or reported anything. A
        # check must report, not abort the run.
        try:
            return subprocess.run(argv, capture_output=True, text=True,
                                  cwd=REPO, timeout=timeout)
        except subprocess.TimeoutExpired:
            return subprocess.CompletedProcess(argv, 124, "", "")

    def client(expr):
        # The door serves ONE session at a time, and `greeting()` has only
        # just closed its socket: a client that connects into that window
        # is accepted and never greeted, and then waits for ever - `repl`
        # has no timeout of its own. A short first attempt and a retry, so
        # losing that race costs fifteen seconds instead of a hundred and
        # twenty. (`AGENTS.md` has this check hanging twice in one battery
        # for exactly this reason.)
        out = None
        for attempt in range(3):
            out = run(["repl", "-e", expr, instance],
                      15 if attempt == 0 else 60)
            if out.returncode != 124:
                return out
        problems.append("the door accepted a client and never greeted it: "
                        "three attempts timed out")
        return out

    def run_se(*args):
        # `bin/se' and not `guile -s ...': the launcher is what parses
        # `--remote', and this is the one check that drives it. It has to
        # run from the tree, which is how it finds the tree.
        return run([os.path.join(REPO, "bin", "se")] + list(args), 60)

    def poke():
        # `buffer-file-name' and `current-buffer' are both the editor's
        # names, which is the point: this is the expression a session had
        # to be able to write on the day it could not.
        answer["greeting"] = greeting()
        # `repl', which is `(scheme-utils repl client)' in a terminal: one
        # expression, its answer, and out. It is a *tool the user has*, not
        # something this tree installs, so a missing one is reported as
        # itself rather than as a back-door failure.
        answer["run"] = client("(buffer-file-name (current-buffer))")
        # ...and the launcher's `--remote', which is `emacsclient' from the
        # other side: it opens a file in the running editor and starts none
        # itself. Two things have to be true afterwards - the editor is
        # visiting the file, and the *screen* shows it, which is what a
        # back-door change did not do until `poll-repl!' was made to
        # redisplay.
        answer["remote"] = run_se("--remote=" + instance, remote)
        answer["after"] = client("(buffer-file-name (current-buffer))")
        answer["no-files"] = run_se("--remote=" + instance)

    try:
        screen = drive([], path, during=poke)
    finally:
        for k, v in saved.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v

    # (the screen that came back is the one after the poke, so what it has
    # to show by now is the file `se --remote' opened - asserted below. The
    # first buffer's own drawing is not checked here: it has been left.)
    if "run" not in answer:
        problems.append("the poke never ran")
        return problems

    out = answer["run"].stdout + answer["run"].stderr
    if "Unbound variable" in out:
        problems.append("the session has none of the editor's names: %r"
                        % out.strip()[-300:])
    elif path not in out:
        problems.append("the session answered %r, expected the editor's "
                        "own %s" % (out.strip()[-300:], path))

    # `se --remote FILE' - the whole point of it, which is the editor
    # showing the file, with no key pressed and no other client.
    if answer["remote"].returncode != 0:
        problems.append("`se --remote' exited %d: %r"
                        % (answer["remote"].returncode,
                           (answer["remote"].stdout
                            + answer["remote"].stderr).strip()[-200:]))
    if remote not in (answer["after"].stdout + answer["after"].stderr):
        problems.append("after `se --remote', the editor's current buffer "
                        "is not %s: %r"
                        % (remote, (answer["after"].stdout
                                    + answer["after"].stderr).strip()[-200:]))
    if "opened remotely" not in screen_of(screen):
        problems.append("the editor did not *draw* the file `se --remote' "
                        "opened: a back-door change is not displayed until "
                        "something repaints")
    # No file is a usage error, not a silent no-op.
    if answer["no-files"].returncode == 0:
        problems.append("`se --remote' with no file succeeded")
    elif "needs a file" not in (answer["no-files"].stdout
                                + answer["no-files"].stderr):
        problems.append("`se --remote' with no file said %r"
                        % (answer["no-files"].stdout
                           + answer["no-files"].stderr).strip()[-200:])

    greeting = answer["greeting"]
    # the banner first: it is the more specific complaint, and a client
    # that got the banner got the prompt after it
    if "Enter `,help' for help." in greeting:
        problems.append("Guile's welcome banner came over the socket: it is "
                        "printed by the *editor's* Guile when the session "
                        "starts, and `%inhibit-welcome-message' is what "
                        "stops it")
    elif "scheme@(guile-user)>" not in greeting:
        problems.append("the first thing the editor said to a client was "
                        "%r, which has no prompt in it" % greeting[:200])
    return problems


# A config directory with **no init file**, for the checks that are about
# the startup screen: everything else here inhibits it, which is the point
# of the one in TEST_CONFIG_HOME.
SPLASH_CONFIG_HOME = tempfile.mkdtemp(prefix='schemacs-splash-config-')

# And one that inhibits it explicitly, for the check that the init file is
# *how* it is inhibited.
NO_SPLASH_CONFIG_HOME = tempfile.mkdtemp(prefix='schemacs-nosplash-config-')
os.makedirs(os.path.join(NO_SPLASH_CONFIG_HOME, 'schemacs'), exist_ok=True)
open(os.path.join(NO_SPLASH_CONFIG_HOME, 'schemacs', 'init.scm'), 'w').write(
    NO_SPLASH_INIT)

# And one that turns the tab line on in every buffer, for the check that
# is about it. `global-tab-line-mode` is the whole of what a user does:
# `tab-line-mode` in each buffer, and the redisplay draws the row.
TAB_LINE_CONFIG_HOME = tempfile.mkdtemp(prefix='schemacs-tabline-config-')
os.makedirs(os.path.join(TAB_LINE_CONFIG_HOME, 'schemacs'), exist_ok=True)
open(os.path.join(TAB_LINE_CONFIG_HOME, 'schemacs', 'init.scm'), 'w').write(
    '(import (schemacs startup))\n'
    '(inhibit-startup-screen #t)\n'
    '(global-tab-line-mode 1)\n')

TAB_BAR_CONFIG_HOME = tempfile.mkdtemp(prefix='schemacs-tabbar-config-')
os.makedirs(os.path.join(TAB_BAR_CONFIG_HOME, 'schemacs'), exist_ok=True)
# A fixed "clock" so the right-aligned item can be read off the row, and
# the format that puts it there - `tab-bar-format-align-right` then
# `tab-bar-format-global`, as Emacs's documentation describes.
open(os.path.join(TAB_BAR_CONFIG_HOME, 'schemacs', 'init.scm'), 'w').write(
    '(import (schemacs startup))\n'
    '(import (schemacs xdisp))\n'
    '(import (schemacs tab-bar))\n'
    '(inhibit-startup-screen #t)\n'
    '(*global-mode-string* (list "CLOCK"))\n'
    '(*tab-bar-format* (list tab-bar-format-tabs tab-bar-format-add-tab\n'
    '                        tab-bar-format-align-right tab-bar-format-global))\n'
    '(tab-bar-mode 1)\n')

# And one that leaves the menu bar *on*, for the check that is about it.
MENUBAR_CONFIG_HOME = tempfile.mkdtemp(prefix='schemacs-menubar-config-')
os.makedirs(os.path.join(MENUBAR_CONFIG_HOME, 'schemacs'), exist_ok=True)
open(os.path.join(MENUBAR_CONFIG_HOME, 'schemacs', 'init.scm'), 'w').write(
    '(import (schemacs startup))\n'
    '(inhibit-startup-screen #t)\n')


DEBUG_CONFIG_HOME = tempfile.mkdtemp(prefix='schemacs-debug-config-')
os.makedirs(os.path.join(DEBUG_CONFIG_HOME, 'schemacs'), exist_ok=True)
open(os.path.join(DEBUG_CONFIG_HOME, 'schemacs', 'init.scm'), 'w').write(
    '(import (schemacs startup))\n'
    '(import (schemacs eval))\n'
    '(inhibit-startup-screen #t)\n'
    '(debug-on-error #t)\n')

DEBUG_QUIT_CONFIG_HOME = tempfile.mkdtemp(prefix='schemacs-debug-quit-config-')
os.makedirs(os.path.join(DEBUG_QUIT_CONFIG_HOME, 'schemacs'), exist_ok=True)
open(os.path.join(DEBUG_QUIT_CONFIG_HOME, 'schemacs', 'init.scm'), 'w').write(
    '(import (schemacs startup))\n'
    '(import (schemacs eval))\n'
    '(inhibit-startup-screen #t)\n'
    '(debug-on-quit #t)\n')


def check_debug_on_error():
    """`debug-on-error` opens the debugger from a command error.

    GNU Emacs's `signal_or_quit` hands an unhandled error to the debugger
    before its own `error` handler reports it (`eval.c:2043-2061`), which
    is where `schemacs/keyboard.scm`'s `with-debugger` sits. The init
    file turns `debug-on-error` on; the buffer is a Scheme expression, so
    `eval-region` over it is a command that raises.

    What only the real key path shows: the default `debug-ignored-errors`
    really keeps an ordinary motion error out of the debugger; an
    ordinary error really opens `*Backtrace*' with the mode line saying
    (Debugger); `c` lets the error on to the echo area, and `q` discards
    it and closes the window - Emacs's top-level, through this tree's
    exit protocol.
    """
    path = "/tmp/pty-check-debug.txt"
    open(path, "w").write("(car (quote ()))\n")
    problems = []
    C_x_h = C_x + b"h"
    # `C-f` at the end of the buffer signals end-of-buffer, which the
    # default `debug-ignored-errors` names - no debugger may appear.
    out = drive([C_x + C_f, path.encode(), RET, C_x_h, C_f], path,
                config=DEBUG_CONFIG_HOME)
    if "Debugger entered" in out:
        problems.append("C-f at the end of the buffer entered the debugger; "
                        "`debug-ignored-errors` names end-of-buffer")
    # An unhandled command error enters the debugger. `eval-region` has
    # no handler of its own (`lread.c:2420`), and the region is selected
    # with C-x h.
    keys = [C_x + C_f, path.encode(), RET, C_x_h, ESC, b"x",
            b"eval-region", RET, WAIT(b"Debugger entered"), b"c"]
    out = drive(keys, path, config=DEBUG_CONFIG_HOME)
    if "Debugger entered--Scheme error:" not in out:
        problems.append("eval-region's error did not open *Backtrace* "
                        "(screen %r)" % screen_of(out)[:300])
    if "(Debugger)" not in out:
        problems.append("*Backtrace* mode line does not say (Debugger) "
                        "(screen %r)" % screen_of(out)[:300])
    # `c` continues, and the error reaches the command loop's reporter.
    if "Wrong type" not in screen_of(out):
        problems.append("`c` did not let the error reach the echo area "
                        "(screen %r)" % screen_of(out)[:300])
    if "*Backtrace*" in screen_of(out):
        problems.append("`c` left the debugger's window up")
    # `q` quits to the top level: the error is discarded, the window is
    # gone, and the editor is alive (C-f still moves).
    keys = [C_x + C_f, path.encode(), RET, C_x_h, ESC, b"x",
            b"eval-region", RET, WAIT(b"Debugger entered"), b"q", C_f]
    out = drive(keys, path, config=DEBUG_CONFIG_HOME)
    final = screen_of(out)
    if "*Backtrace*" in final:
        problems.append("`q` in the debugger did not close its window "
                        "(screen %r)" % final[:300])
    if "Wrong type" in final:
        problems.append("`q` let the error be reported; it should go to "
                        "the top level (screen %r)" % final[:300])
    if "pty-check-debug.tx" not in final:
        problems.append("the editor left the buffer after `q` "
                        "(screen %r)" % final[:300])
    return problems


def check_debug_on_quit():
    """`debug-on-quit` opens the debugger for C-g.

    A C-g is the key `keyboard-quit` is bound to, and it signals quit;
    `signal_or_quit` then asks `maybe_call_debugger`, whose quit branch is
    `debug-on-quit` alone (`eval.c:2225`). The header names the quit the
    way `error-message-string` renders it - Emacs prints the error object
    `(quit)`, this tree's record has no printer, so the header shows the
    message; `q` then goes to the top level, leaving the editor alive.

    The init file sets `debug-on-quit`; `q` is sent through the
    recursive edit and a `C-f` after it proves the loop still runs.
    """
    path = "/tmp/pty-check-debug-quit.txt"
    open(path, "w").write("hello\n")
    problems = []
    keys = [C_x + C_f, path.encode(), RET,
            b"\x07", WAIT(b"Debugger entered"), b"q", C_f]
    out = drive(keys, path, config=DEBUG_QUIT_CONFIG_HOME)
    if "Debugger entered--Scheme error: Quit" not in out:
        problems.append("C-g with `debug-on-quit` did not open the debugger "
                        "saying Quit (screen %r)" % screen_of(out)[:300])
    final = screen_of(out)
    if "*Backtrace*" in final:
        problems.append("`q` in the quit debugger did not close its window "
                        "(screen %r)" % final[:300])
    if "pty-check-debug-quit" not in final:
        problems.append("the editor left the buffer after `q` "
                        "(screen %r)" % final[:300])
    return problems


def check_splash():
    """The startup screen, from `schemacs/startup.scm'.

    GNU Emacs's splash is Lisp that builds its own text; this one is a
    file of text, `splash.txt', looked for on the load path - and the tree
    ships one at `schemacs/splash.txt', beside its libraries, which is
    what a run here finds (`se` is started with the tree as its own directory).

    Four things, which are what Emacs's own splash does with
    `command-line-1''s `(display-startup-screen (> displayable-buffers-len
    0))' (`startup.el:3125'):

      * with no file arguments it *is* the screen;
      * with one, the frame is split and the splash is the **lower**
        window - Emacs's `display-buffer' against its `switch-to-buffer';
      * `q' leaves it (`exit-splash-screen' is `quit-window'), which is
        only visible because `quit-window' now gives the window another
        buffer when it is the frame's only one;
      * and an init file that says `(import (schemacs startup))'
        and `(inhibit-startup-screen #t)' - the variable is
        `startup.el''s and lives in that library, so the file imports it -
        means it never appears at all.
    """
    problems = []

    # 1. no file arguments: the splash, read-only, in the whole frame
    rows = screen_of(drive([], None, config=SPLASH_CONFIG_HOME)).split("\n")
    modelines = [r for r in rows if "*Schemacs*" in r]
    if not modelines:
        problems.append("with no file argument the startup screen is not the "
                        "buffer on show: %r" % "\n".join(rows[-3:]))
    elif "%%" not in modelines[0]:
        problems.append("its mode line does not say the buffer is read-only: "
                        "%r" % modelines[0])

    # 2. a file argument: the file above, the splash below
    path = "/tmp/pty-check-splash.txt"
    open(path, "w").write("the file above\n")
    screen = screen_of(drive([], path, config=SPLASH_CONFIG_HOME))
    rows = screen.split("\n")
    above = [i for i, r in enumerate(rows) if "the file above" in r]
    below = [i for i, r in enumerate(rows) if "*Schemacs*" in r]
    if not above:
        problems.append("the file named on the command line is not shown")
    if not below:
        problems.append("the splash is not shown below it: %r"
                        % "\n".join(rows[-4:]))
    elif above and below[0] < above[0]:
        problems.append("the splash is *above* the file it should be below")

    # 3. `q' leaves it
    screen = screen_of(drive([b"q"], None, config=SPLASH_CONFIG_HOME))
    if "*Schemacs*" in screen:
        problems.append("`q' did not leave the startup screen: %r"
                        % screen[-300:])

    # 4. and the init file's setting inhibits it
    screen = screen_of(drive([], None, config=NO_SPLASH_CONFIG_HOME))
    if "*Schemacs*" in screen:
        problems.append("an init file that imports `(schemacs startup)' "
                        "and sets `inhibit-startup-screen' did not inhibit the "
                        "startup screen")
    return problems


# `*scratch*' at startup - `initial-scratch-message', `initial-major-mode'
# and the two startup hooks. The init file inhibits the startup screen so
# the buffer itself is what the frame shows, adds the two hooks, and each
# appends a letter to a file: `ew` is `emacs-startup-hook` then
# `window-setup-hook`, which is `startup.el`'s order at both of its sites.
SCRATCH_CONFIG_HOME = tempfile.mkdtemp(prefix='schemacs-scratch-config-')
os.makedirs(os.path.join(SCRATCH_CONFIG_HOME, 'schemacs'), exist_ok=True)
SCRATCH_HOOK_LOG = os.path.join(SCRATCH_CONFIG_HOME, 'hooks.txt')
open(os.path.join(SCRATCH_CONFIG_HOME, 'schemacs', 'init.scm'), 'w').write(
    '(import (schemacs startup))\n'
    '(inhibit-startup-screen #t)\n'
    '(define (log-hook! s)\n'
    '  (let ((out (open-file "%s" "a")))\n'
    '    (display s out)\n'
    '    (close-port out)))\n'
    '(add-hook *emacs-startup-hook* (lambda () (log-hook! "e")))\n'
    '(add-hook *window-setup-hook* (lambda () (log-hook! "w")))\n'
    % SCRATCH_HOOK_LOG)


def check_tmm():
    """The text-mode menu bar (`tmm-menubar`) through M-`.

    The init adds a Zebra > Young Item menu entry whose command says
    TMM-OK, then M-` opens tmm's minibuffer menu, the shortcut keys walk
    into the submenu and run the command.
    """
    d = tempfile.mkdtemp(prefix="pty-tmm-")
    cfg = os.path.join(d, "xdg")
    os.makedirs(os.path.join(cfg, "schemacs"))
    open(os.path.join(cfg, "schemacs", "init.scm"), "w").write(
        NO_SPLASH_INIT
        + "(import (schemacs keymap) (schemacs command))\n"
        + "(define-command (tmm-check-ping) \"Test.\" (interactive) (message \"TMM-OK\"))\n"
        + "(let ((m (make-sparse-keymap)))\n"
        + "  (define-key m (vector 'young) (cons \"Young Item\" tmm-check-ping))\n"
        + "  (let ((bar (lookup-key *default-keymap* (vector 'menu-bar))))\n"
        + "    (define-key bar (vector 'zebra) (cons \"Zebra\" m))))\n")
    screen = screen_of(drive([b"\x1b`",
                              WAIT(b"up/down to change"),
                              b"z",
                              b"y",
                              WAIT(b"TMM-OK")],
                             None, config=cfg))
    problems = []
    if "gave up waiting" in screen:
        problems.append("the tmm menu never ran the item: %r" % screen)
    elif "TMM-OK" not in screen:
        problems.append("TMM-OK is not on screen: %r" % screen[-200:])
    return problems


def check_shell():
    """`shell' starts an inferior shell in Shell mode.

    The init imports `(schemacs shell)` and calls `(shell)'; the keys
    type a command whose answer only the shell can compute, so "PTS-42"
    proves the process, the mode and the comint filter all work. The mode
    line must say "Shell".
    """
    d = tempfile.mkdtemp(prefix="pty-shell-")
    cfg = os.path.join(d, "xdg")
    os.makedirs(os.path.join(cfg, "schemacs"))
    open(os.path.join(cfg, "schemacs", "init.scm"), "w").write(
        NO_SPLASH_INIT
        + "(import (schemacs shell))\n"
        + "(shell)\n")
    screen = screen_of(drive([WAIT(b"Shell"),
                              b"echo PTS-$((6*7))", b"\r",
                              WAIT(b"PTS-42")],
                             None, config=cfg))
    problems = []
    if "gave up waiting" in screen:
        problems.append("the shell buffer never came up: %r" % screen)
    else:
        if "Shell" not in screen:
            problems.append("the mode line does not say Shell: %r"
                            % screen[-200:])
        if "PTS-42" not in screen:
            problems.append("the shell's answer is not on screen: %r"
                            % screen[-200:])
    return problems


def check_comint():
    """A `comint-mode` buffer: RET sends the input, the shell answers.

    `comint.el`'s whole loop in a real terminal: the init makes a
    `/bin/sh' comint buffer and shows it, the keys type a command and
    press RET (bound to `comint-send-input`, which Emacs binds to
    control-M - the same key), and the shell's echo of the command and
    its output must both reach the screen. The mode line must say
    "Comint", which is the `define-derived-mode` name.
    """
    d = tempfile.mkdtemp(prefix="pty-comint-")
    cfg = os.path.join(d, "xdg")
    os.makedirs(os.path.join(cfg, "schemacs"))
    open(os.path.join(cfg, "schemacs", "init.scm"), "w").write(
        NO_SPLASH_INIT
        + "(import (schemacs comint) (schemacs buffer) (schemacs window))\n"
        + "(switch-to-buffer (make-comint \"ptysh\" \"/bin/sh\"))\n")
    # **The answer is computed by the shell**, so the typed text cannot
    # satisfy the assertion: "PTC-42" appears only if RET sent the
    # command and the shell ran it.
    screen = screen_of(drive([WAIT(b"Comint"),
                              b"echo PTC-$((6*7))", b"\r",
                              WAIT(b"PTC-42")],
                             None, config=cfg))
    problems = []
    if "gave up waiting" in screen:
        problems.append("the comint buffer never came up: %r" % screen)
    else:
        if "Comint" not in screen:
            problems.append("the mode line does not say Comint: %r"
                            % screen[-200:])
        if "PTC-42" not in screen:
            problems.append("the shell's answer is not on screen: %r"
                            % screen[-200:])
    return problems


def check_inf_groovy():
    """An inferior Groovy (groovysh) process, end to end.

    `inf-groovy.el`'s whole path in a real terminal: the init imports
    the library and calls `run-groovy` on a stand-in for groovysh, which
    prints the interpreter's prompt and answers each line with "GOT ...".
    The answer is *computed by the child*, so "GOT println 1" can only be
    on screen if `run-groovy` made the comint buffer, `inferior-groovy-mode`
    installed the prompt regexp and the shell minor mode, and RET sent
    the line. The mode line must say "Inferior Groovy" and carry the
    " Shell-Compile" lighter.
    """
    d = tempfile.mkdtemp(prefix="pty-inf-groovy-")
    prog = os.path.join(d, "fakegroovysh")
    with open(prog, "w") as f:
        f.write("#!/bin/sh\n"
                "printf 'groovy:000> '\n"
                "while IFS= read -r line; do\n"
                "  printf 'GOT %s\\n' \"$line\"\n"
                "  printf 'groovy:000> '\n"
                "done\n")
    os.chmod(prog, 0o755)
    cfg = os.path.join(d, "xdg")
    os.makedirs(os.path.join(cfg, "schemacs"))
    open(os.path.join(cfg, "schemacs", "init.scm"), "w").write(
        NO_SPLASH_INIT
        + "(import (schemacs external groovy-modes inf-groovy))\n"
        + "(run-groovy \"%s\")\n" % prog)
    screen = screen_of(drive([WAIT(b"Inferior Groovy"),
                              WAIT(b"groovy:000>"),
                              b"println 1", b"\r",
                              WAIT(b"GOT println 1")],
                             None, config=cfg))
    problems = []
    if "gave up waiting" in screen:
        problems.append("the inferior groovy buffer never spoke: %r"
                        % screen[-300:])
        return problems
    if "Inferior Groovy" not in screen:
        problems.append("the mode line does not say Inferior Groovy: %r"
                        % screen[-200:])
    if "Shell-Compile" not in screen:
        problems.append("the Shell-Compile lighter is not on the mode line: %r"
                        % screen[-200:])
    if "GOT println 1" not in screen:
        problems.append("the child's answer is not on screen: %r"
                        % screen[-300:])
    return problems


def check_scratch():
    """`*scratch*' at startup: its message, its mode, and the hooks.

    The front ends make the buffer before `command-line-1' runs, so the
    message comes from `startup.el:3015-3021`'s "if *scratch* exists and
    is empty, insert initial-scratch-message" and the mode from
    `:1723-1727`'s "if *scratch* exists and init file didn't change its
    mode, initialize it". `C-x C-f` in the message is
    `substitute-command-keys` on Emacs's own `\\[find-file]`.

    And with `inhibit-startup-screen' set - which this init does - Emacs
    still runs `emacs-startup-hook' and `window-setup-hook', in
    `normal-top-level`'s tail (`startup.el:807`, `:848`); measured on
    Emacs 31.1 both ways. So the log's `ew` is the proof they ran at all,
    and in their order.
    """
    problems = []
    try:
        os.unlink(SCRATCH_HOOK_LOG)
    except OSError:
        pass
    screen = screen_of(drive([], None, config=SCRATCH_CONFIG_HOME))
    rows = screen.split("\n")
    if "This buffer is for text that is not saved" not in screen:
        problems.append("with no file argument *scratch* does not show "
                        "initial-scratch-message: %r" % "\n".join(rows[:3]))
    if "C-x C-f" not in screen:
        problems.append("the message's `\\[find-file]` was not substituted: "
                        "%r" % "\n".join(rows[:3]))
    if not any("(Lisp Interaction)" in r for r in rows):
        problems.append("the mode line does not say (Lisp Interaction), so "
                        "*scratch* did not get `initial-major-mode`: %r"
                        % [r for r in rows if MODE_LINE_RE.search(r)][:2])
    try:
        log = open(SCRATCH_HOOK_LOG).read()
    except OSError:
        log = ""
    if log != "ew":
        problems.append("`emacs-startup-hook` and `window-setup-hook` did not "
                        "both run, in that order, with the startup screen "
                        "inhibited (log %r)" % log)
    return problems


def check_metahelp():
    """`C-h ?` - `help-for-help` and the `make-help-screen` machinery.

    GNU Emacs's `C-h ?` prints `"(Type <next> or <prior> to scroll, C-s to
    search, or C-q to exit.)"` and the option sections, with each command
    written as its *key* (`\\[describe-bindings]` -> "C-h b").
    `help--help-screen` (`help-macro.el:105`) shows that text in
    ` *Metahelp*` and reads options through `help-map` until one runs.

    Three things are driven: the screen, an option (`b` runs
    `describe-bindings` and gives the window back), and the way out
    (`C-g` leaves it) - plus `C-h C-h`, which is the same command by
    Emacs's own binding (`help.el:62`).
    """
    path = "/tmp/pty-check-metahelp.txt"
    open(path, "w").write("help me\n")
    problems = []

    out = drive([C_h + b"?", WAIT(b"Commands, Keys and Functions")], path)
    if "gave up waiting" in out:
        problems.append("C-h ? never drew the option screen: %r" % out[-300:])
    screen = screen_of(out)
    if "Commands, Keys and Functions" not in screen:
        problems.append("C-h ? did not show the section heading: %r"
                        % screen[-300:])
    # A row's description, and its command shown as the key that runs it -
    # `substitute-command-keys` on `\[describe-bindings]`.
    if "Show all key bindings" not in screen:
        problems.append("C-h ? did not show describe-bindings' row: %r"
                        % screen[-300:])
    if "C-h b" not in screen:
        problems.append("C-h ? did not substitute describe-bindings' key: "
                        "%r" % screen[-300:])
    if "*Metahelp*" not in screen:
        problems.append("the screen is not much emacs's *Metahelp*: %r"
                        % screen[-300:])

    # An option runs its command from the metahelp and takes no window
    # with it: `(when config (set-window-configuration config))' before
    # `call-interactively`.
    out = drive([C_h + b"?", WAIT(b"Commands, Keys and Functions"),
                 b"b", WAIT(b"Global Bindings")], path)
    screen = screen_of(out)
    if "gave up waiting" in out:
        problems.append("typing `b' in the option screen did not run "
                        "describe-bindings: %r" % out[-300:])
    elif "Global Bindings" not in screen or "*Metahelp*" in screen:
        problems.append("`b' ran but left the metahelp on screen: %r"
                        % screen[-300:])

    # C-g leaves the screen and the file comes back, through the
    # `dynamic-wind` the C spells `unwind-protect`.
    out = drive([C_h + b"?", WAIT(b"Commands, Keys and Functions"),
                 b"\x07"], path)
    screen = screen_of(out)
    if "*Metahelp*" in screen:
        problems.append("C-g left the metahelp on screen: %r" % screen[-300:])

    # Emacs binds `C-h C-h` to the same command (`help.el:62`).
    out = drive([C_h + C_h, WAIT(b"Commands, Keys and Functions")], path)
    if "gave up waiting" in out:
        problems.append("C-h C-h did not open the option screen: %r"
                        % out[-300:])
    return problems


def check_describe_key_meta():
    """`C-h k M-:` - the read's answer rule and the ESC meta prefix.

    A terminal sends `M-:` as ESC then `:`, so this drives both halves of
    the fix at once: `read-key-sequence` folds the two into the meta
    event (Emacs's `meta_prefix_char` step, `keyboard.c:11829`), and
    `%read-key-sequence-answer` must answer a *vector* for it
    (`make_event_array`, `alloc.c:3691`: only events below 0200 after
    discarding the meta bit fit a string) instead of calling
    `integer->char` on 134217786 - which raised "Value out of range -1
    to <1114111>: 134217786" in the reported bug.

    The waits are the prompt and "It is bound to"; the assertions are on
    text neither marker contains (the WAIT-marker trap).
    """
    path = "/tmp/pty-check-dkm.txt"
    open(path, "w").write("hello\n")
    problems = []
    out = drive([C_h + b"k", WAIT(b"Describe the following key"),
                 b"\x1b:", WAIT(b"It is bound to")], path)
    screen = screen_of(out)
    if "gave up waiting" in out:
        problems.append("C-h k M-: never described the key: %r"
                        % out[-400:])
    if "runs the command eval-expression" not in screen:
        problems.append("C-h k M-: did not name eval-expression: %r"
                        % screen[-400:])
    if "out of range" in out:
        problems.append("the read raised integer->char on the meta event: "
                        "%r" % out[-400:])
    return problems


def check_switch_buffer():
    """`C-x b': the prompt, a name that exists, and a name that does not.

    Three things, each of them Emacs 31's own behaviour, measured in an
    `emacs -nw` pty on the same keys:

      * `C-x b' prompts `Switch to buffer (default ...): ' - the default
        is `(other-buffer)', which is what `read-buffer-to-switch' passes
        to `read-buffer';
      * a name typed out in full and RET'd takes it, and RET *leaves*:
        `completion--complete-and-exit' exits on a valid completion
        (`minibuffer.el:2145');
      * a name that is *not* a buffer is accepted too, and the buffer is
        made - with `confirm-after-completion' and no TAB before the RET
        there is nothing to confirm, so Emacs creates it. That is what
        used to answer "[No match]" and refuse.

    And the failure this is really for: `buffer-name-history` was a
    *parameter* where a history record was wanted, so RET raised
    "Wrong type argument: #<<parameter> ...>" and the minibuffer never
    left - while the prompt itself looked perfectly healthy, because a
    history is only read when the answer is added to it.
    """
    path = "/tmp/pty-check-switch.txt"
    open(path, "w").write("SWITCH-ONE\n")
    problems = []

    out = drive([C_x + b"b"], path)
    if "Switch to buffer (default " not in out:
        problems.append("C-x b did not prompt: %r" % out[-200:])

    # a name that exists: RET takes it and leaves the minibuffer
    out = drive([C_x + b"b", b"*scratch*", RET], path)
    if "Wrong type argument" in out:
        problems.append("RET reported a wrong type argument: %r" % out[-300:])
    mode = [r for r in screen_of(out).split("\n") if MODE_LINE_RE.search(r)]
    if not mode or "*scratch*" not in mode[-1]:
        problems.append("C-x b *scratch* RET did not switch to it: %r"
                        % (mode[-1][:60] if mode else None,))

    # a name that does not exist: RET makes it
    out = drive([C_x + b"b", b"pty-fresh", RET], path)
    if "[No match]" in out:
        problems.append("a name that is not a buffer yet was refused: %r"
                        % out[-300:])
    mode = [r for r in screen_of(out).split("\n") if MODE_LINE_RE.search(r)]
    if not mode or "pty-fresh" not in mode[-1]:
        problems.append("C-x b pty-fresh RET did not make and show the buffer: "
                        "%r" % (mode[-1][:60] if mode else None,))

    # TAB first, then RET: now there *is* something to confirm, and the
    # prompt stays up - Emacs's `confirm-after-completion' rule, where
    # `last-command' is one of `minibuffer-confirm-exit-commands'
    out = drive([C_x + b"b", b"SWI", TAB, RET], path)
    # The message replaces `[No match]`; the unchanged `[` and `o` are
    # skipped by the partial redraw, so read the reconstructed screen
    # rather than the raw byte stream.
    if "[Confirm]" not in screen_of(out):
        problems.append("TAB then RET did not ask for confirmation: %r"
                        % out[-300:])
    return problems



def check_help_bindings():
    """`C-h b' shows the key bindings, and `q` closes the help window.

    `describe-bindings` (help.el:849) writes the sections in precedence
    order through `describe-buffer-bindings` (keymap.c:2834) and
    `help--describe-map-tree` (help.el:1638): a `MAJOR MODE Major Mode
    Bindings` heading, a `Global Bindings` one, the `Key             Binding`
    column heading, and one row per key sorted with integers first and
    symbols in the natural version order. What is asserted here is what
    Emacs 31.1 in a pty prints for the same keys: the heading, the two
    sections, and the rows this tree binds - `C-x b` for
    `switch-to-buffer` and `C-h b` for `describe-bindings` itself.
    """
    path = "/tmp/pty-check-help.txt"
    open(path, "w").write("help me\n")
    problems = []

    # **`WAIT`, because the editor is silent while it fills *Help***:
    # `describe-bindings` inserts the whole listing and fontifies it, and
    # that takes longer than the quiet window once any lisp-family mode
    # has run in the session (measured: ~510 ms against ~13 ms before;
    # see AGENTS.md, "Starting lisp-interaction-mode makes every later
    # fontification 40x slower"). A quiet-window check would kill the
    # editor mid-command.
    out = drive([C_h + b"b", WAIT(b"Global Bindings")], path)
    if "gave up waiting" in out:
        problems.append("C-h b never drew the bindings: %r" % out[-300:])
    if "Global Bindings" not in out:
        problems.append("C-h b did not show Global Bindings: %r" % out[-300:])
    if "Key             Binding" not in out:
        problems.append("C-h b did not print the column heading: %r"
                        % out[-300:])
    # The rows the help window actually shows: the map is sorted, so the
    # control keys come first. `set-mark-command` and
    # `beginning-of-line` are Emacs's own first two on a terminal too.
    if "set-mark-command" not in out:
        problems.append("C-@'s row is missing from the listing: %r"
                        % out[-300:])
    if "beginning-of-line" not in out:
        problems.append("C-a's row is missing from the listing: %r"
                        % out[-300:])
    # A map with no bindings of its own gets no section - measured on
    # Emacs 31.1: a `.txt' buffer in text-mode prints "Global Bindings"
    # and no major-mode section at all.
    if "Major Mode Bindings" in out:
        problems.append("text-mode's empty map was given a section: %r"
                        % out[-300:])

    # `q` is `special-mode-map`'s, reached through `help-mode-map`'s
    # parent - but it is the *selected* window's key, and the display
    # does not select the help window (`help-window-select` is nil, as
    # in Emacs), so `C-x o` goes there first.
    out = drive([C_h + b"b", WAIT(b"Global Bindings"), C_x + b"o", b"q",
                 WAIT(b"pty-check-help.txt")], path)
    if WAIT_TIMED_OUT in out:
        problems.append("the help window did not close on q: %r" % out[-300:])
    if "*Help*" in screen_of(out):
        problems.append("q left the *Help* window up: %r" % screen_of(out)[-200:])
    return problems


def check_help_describe():
    """`C-h f`, `C-h v` and `C-h k` - the three describe commands.

    `describe-function` writes "NAME is an interactive command." and
    "It is bound to C-f." (help-fns.el's shape, less the usage line and
    the file - see DEPARTURES.md); `describe-variable` writes
    "NAME's value is V" and the documentation; `describe-key` writes
    "KEY runs the command NAME, which is ". The phrases asserted are
    Emacs 31.1's own for the same keys, minus the two documented
    departures.
    """
    path = "/tmp/pty-check-describe.txt"
    open(path, "w").write("describe me\n")
    problems = []

    out = drive([C_h + b"f", WAIT(b"Describe function: "),
                 b"forward-char", RET], path)
    if "forward-char is an interactive command." not in out:
        problems.append("C-h f did not describe forward-char: %r" % out[-300:])
    # "C-f" carries the `help-key-binding` face, so the raw stream has
    # escape sequences inside the sentence; assert the plain run.
    if "It is bound to " not in out:
        problems.append("C-h f did not print its key binding: %r" % out[-300:])

    out = drive([C_h + b"v", WAIT(b"Describe variable: "),
                 b"*search-ring-max*", RET], path)
    if "'s value is " not in out:
        problems.append("C-h v did not print the value: %r" % out[-300:])
    if "Maximum length of search ring" not in out:
        problems.append("C-h v did not print the documentation: %r"
                        % out[-300:])

    # The prompt is `help--read-key-sequence`'s own sentence, measured
    # on Emacs 31.1.
    prompt = b"Describe the following key, mouse click, or menu item: "
    out = drive([C_h + b"k", WAIT(prompt), b"\x06"], path)
    screen = screen_of(out)
    if "runs the command " not in screen or "forward-char" not in screen:
        problems.append("C-h k did not describe C-f: %r" % out[-300:])

    # C-h c answers in the echo area with the same sentence. The echo
    # row is redrawn in pieces by partial updates, so read the screen.
    out = drive([C_h + b"c", WAIT(prompt), b"\x06"], path)
    screen = screen_of(out)
    if "runs the command " not in screen or "forward-char" not in screen:
        problems.append("C-h c did not name C-f's command: %r" % out[-300:])

    # C-h w: "forward-char (C-f)" - C-f is fontified, so assert the
    # plain run before it.
    out = drive([C_h + b"w", WAIT(b"Where is command: "),
                 b"forward-char", RET], path)
    if "forward-char (" not in out:
        problems.append("C-h w did not list C-f: %r" % out[-300:])

    # C-h m: the .txt buffer is in text-mode, so the outline heading
    # (`describe-mode-outline` is t in Emacs 31 too) names it.
    out = drive([C_h + b"m"], path)
    if "Major mode text-mode" not in out:
        problems.append("C-h m did not name the major mode: %r" % out[-300:])
    if "The major mode is " not in out:
        problems.append("C-h m did not describe the major mode: %r"
                        % out[-300:])

    # C-h s: the syntax table's rows, with the describer's text. `WAIT`
    # for the same reason as `C-h b` above - the syntax description is
    # long and the editor is silent while it is fontified.
    out = drive([C_h + b"s", WAIT(b"which means:")], path)
    if "gave up waiting" in out:
        problems.append("C-h s never drew the description: %r" % out[-300:])
    if "which means:" not in out or "punctuation" not in out:
        problems.append("C-h s did not describe the syntax table: %r"
                        % out[-300:])

    # C-h o: the symbol's function or variable description.
    out = drive([C_h + b"o", WAIT(b"Describe symbol: "),
                 b"forward-char", RET], path)
    if "forward-char is an interactive command." not in out:
        problems.append("C-h o did not describe the command: %r" % out[-300:])
    return problems


def check_indent():
    """`C-M-q' indents the sexp, and `M-)' closes and reindents.

    GNU Emacs's `indent-sexp' is `lisp-mode.el:1449' and is on `C-M-q' in
    `lisp-mode-shared-map' (`:818'); `move-past-close-and-reindent' is
    `lisp.el:969' and is on `M-)' (`bindings.el:1671'). Both are looked at
    on the file after `C-x C-s', so what is compared is the bytes Emacs
    31.1 writes for the same keys - measured with `emacs -Q --batch' on
    the same text.

    The engine under them is `calculate-lisp-indent'; the second half of
    this check is the case that made the scanner fix: an escaped quote in
    a character literal (`?\\"') must not open a string, or every line
    after it indents as "inside a string".
    """
    path = "/tmp/pty-check-indent.el"
    open(path, "w").write("(defun foo (a b)\n(let ((x 1))\n(+ x a)))\n")
    problems = []
    # C-M-q is ESC then C-q, as a terminal sends a control key with the
    # meta prefix. (`C-x C-q' is `read-only-mode', a different key.)
    drive([ESC + b"\x11", C_x + C_s], path)
    got = open(path).read()
    want = "(defun foo (a b)\n  (let ((x 1))\n    (+ x a)))\n"
    if got != want:
        problems.append("C-M-q indented to %r, Emacs gives %r" % (got, want))

    # M-) on a list whose close paren sits on its own line: the line is
    # joined up and what follows is reindented.
    path2 = "/tmp/pty-check-mpcr.el"
    open(path2, "w").write("(defun foo ()\n  (a b\n       )\n  (c))\n")
    # Point must be *inside* the list for `up-list' to find its close:
    # from the top of the file Emacs signals "Unbalanced parentheses" too.
    # Line 3 is the one holding the lone `)'.
    drive([DOWN, DOWN, ESC + b")", C_x + C_s], path2)
    got2 = open(path2).read()
    want2 = "(defun foo ()\n  (a b)\n  \n  (c))\n"
    if got2 != want2:
        problems.append("M-) left %r, Emacs gives %r" % (got2, want2))

    return problems

def check_kill_buffer():
    """`C-x k' prompts for the buffer, and says nothing when it kills.

    GNU Emacs's `kill-buffer' is `"bKill buffer: "' (`buffer.c:1890'), so
    the key puts up a prompt whose default is the current buffer and RET
    takes it; the command had no interactive argument here, so a name
    typed at it was ignored and it could only ever kill the buffer it was
    called from.

    And Emacs prints *nothing* on the way out - measured,
    `(current-message)' is nil after `(kill-buffer "zz")'. The
    `"Killed <name>"' line this used to draw was this tree's own.

    `b' is "name of existing buffer" (`callint.c:468'), so a name that
    matches nothing is refused rather than making one, which is the other
    half of what is checked here.
    """
    path = "/tmp/pty-check-kill.txt"
    open(path, "w").write("KILL-ME\n")
    problems = []

    # the prompt, and it names the buffer being killed as its default
    out = drive([C_x + b"k"], path)
    if "Kill buffer (default " not in out:
        problems.append("C-x k did not prompt: %r" % out[-200:])
    if "pty-check-kill.txt" not in out:
        problems.append("C-x k's default was not the current buffer: %r"
                        % out[-200:])

    # RET takes the default and kills it: the window is given another
    # buffer, and nothing is said about the one that went
    out = drive([C_x + b"k", RET], path)
    mode = [r for r in screen_of(out).split("\n") if MODE_LINE_RE.search(r)]
    if not mode or "pty-check-kill.txt" in mode[-1]:
        problems.append("C-x k RET did not kill and replace the buffer: %r"
                        % (mode[-1][:60] if mode else None,))
    if "Killed" in out:
        problems.append("C-x k said something in the echo area: %r"
                        % out[-200:])

    # a name that is not a buffer is refused *by the prompt*: `b' is
    # "name of existing buffer" and `read-buffer' is called with
    # REQUIRE-MATCH t (`minibuf.c'), so `minibuffer-complete-and-exit'
    # says "[No match]" and the minibuffer does not leave. That is
    # Emacs's own text for it (`minibuffer.el:2100'). The `No buffer
    # named' error inside `kill-buffer' is the *programmatic* path -
    # `nsberror' - and is not reachable from the key.
    out = drive([C_x + b"k", b"no-such-buffer-here", RET], path)
    if "[No match]" not in out:
        problems.append("C-x k with a name that is not a buffer was not "
                        "refused by the prompt: %r" % out[-300:])

    # **The modified-buffer question**, which is a second question and only
    # asked when the buffer visits a file and has unsaved changes
    # (`kill-buffer--possibly-save', `simple.el:11568'). Emacs 31.1's own
    # text on this key, measured in a pty:
    #
    #   Buffer pty-check-kill.txt modified; kill anyway? (yes/no/save and then kill)
    #
    # It went unasked for a long time and the command *raised* instead:
    # `read-multiple-choice' read its LONG-FORM argument from index 3 of
    # its rest list, where the value is at 2, so LONG-FORM was never true,
    # the branch that is not implemented was taken every time, and `C-x k'
    # on a modified buffer reported an internal error to the user. The
    # three answers below are the whole of the question: `n' leaves the
    # buffer and the file alone, `y' kills without saving, and `s' saves
    # and *then* kills, which is the one an answer can be seen in the file
    # on disk for.
    #
    # **The assertion is on the choices, not on the words the WAIT was
    # waiting for.** `WAIT` writes the text it gave up on into the screen
    # it returns (`[[harness: gave up waiting for ...]]`), so asserting on
    # that text passes even when the prompt never came up at all - which
    # is exactly how the first version of this check passed while the
    # editor was raising.
    asked = "(yes/no/save and then kill)"

    open(path, "w").write("KILL-ME\n")
    out = drive([b"x", C_x + b"k", WAIT(b"Kill buffer"), RET,
                 WAIT(b"modified; kill anyway?"), b"n", RET], path)
    if asked not in out:
        problems.append("C-x k on a modified buffer did not ask its "
                        "question: %r" % out[-300:])
    # `n' leaves it alive, so its name is still on the mode line ...
    mode = [r for r in screen_of(out).split("\n") if MODE_LINE_RE.search(r)]
    if not mode or "pty-check-kill.txt" not in mode[-1]:
        problems.append("answering n killed the buffer anyway: %r"
                        % (mode[-1][:60] if mode else None,))
    # ... and the file was not written.
    if open(path).read() != "KILL-ME\n":
        problems.append("answering n wrote the buffer anyway: %r"
                        % open(path).read())

    # `y' kills it without saving, so the file is unchanged *and* the
    # window is showing something else now.
    open(path, "w").write("KILL-ME\n")
    out = drive([b"x", C_x + b"k", WAIT(b"Kill buffer"), RET,
                 WAIT(b"modified; kill anyway?"), b"y", RET], path)
    mode = [r for r in screen_of(out).split("\n") if MODE_LINE_RE.search(r)]
    if not mode or "pty-check-kill.txt" in mode[-1]:
        problems.append("answering y did not kill the buffer: %r"
                        % (mode[-1][:60] if mode else None,))
    if open(path).read() != "KILL-ME\n":
        problems.append("answering y saved before killing: %r"
                        % open(path).read())

    # `s' saves and then kills: the change reaches the file.
    open(path, "w").write("KILL-ME\n")
    drive([b"x", C_x + b"k", WAIT(b"Kill buffer"), RET,
           WAIT(b"modified; kill anyway?"), b"s", RET], path)
    if open(path).read() != "xKILL-ME\n":
        problems.append("answering s did not save before killing: %r"
                        % open(path).read())
    return problems


def check_imports():
    """The user's environment - `imports.scm' - for `M-:', the REPL and the
    init file.

    The three consumers are code the editor did not write, and so the three
    with no library to write an import in for them. GNU Emacs has one
    obarray and they all just reach into it; this tree's names live in one
    library per Emacs file, so `(schemacs loadup)' builds a module
    for them - the whole editor, or `$XDG_CONFIG_HOME/imports.scm' when the
    user has one.

    Three things, each of which was a separate bug before it existed:

      * an init file can call `message' with **no import**, as an Emacs
        init file needs no `require' - it is evaluated in that module;
      * `M-:' reaches the editor's names from inside a command, which
        `(current-module)' did not (the module current while a command's
        interactive spec is being evaluated is the command's own library);
      * a user's `imports.scm' that does **not** name the editor leaves it
        out - "full control over what is imported into his default
        environment", so a file replaces the default rather than adding to
        it.
    """
    problems = []
    # **THE DOOR IS A SOCKET AND ITS NAME IS ITS ADDRESS**, so this check names
    # the editor's door instead of counting on a port it chose - the same three
    # lines as the `back-door' check, and for the same reason.
    instance = "pty-check-imports"
    cfg = tempfile.mkdtemp(prefix="schemacs-imports-")
    os.makedirs(os.path.join(cfg, "schemacs"))
    open(os.path.join(cfg, "schemacs", "init.scm"), "w").write(
        '(message "INIT-RAN")\n(inhibit-startup-screen #t)\n')
    open(os.path.join(cfg, "schemacs", "imports.scm"), "w").write(
        "(import (schemacs imports))\n")
    path = "/tmp/pty-check-imports.txt"
    open(path, "w").write("hello\n")

    # the door is how the screen is read back, and `M-:' is the second
    # consumer - both at once in one run
    saved = {k: os.environ.get(k)
             for k in ("SCHEMACS_REPL", "SCHEMACS_INSTANCE", "XDG_RUNTIME_DIR")}
    os.environ["SCHEMACS_REPL"] = "1"
    os.environ["SCHEMACS_INSTANCE"] = instance
    os.environ["XDG_RUNTIME_DIR"] = tempfile.mkdtemp(prefix="schemacs-imports-rt-")

    answer = {}

    def during():
        # `repl', the shared CLI, is the same door the `back-door' check uses:
        # one expression, its answer, and out.
        r = subprocess.run(
            ["repl", "-e",
             '(with-current-buffer (get-buffer "*Messages*") (buffer-string))',
             instance],
            capture_output=True, text=True, timeout=90)
        answer["messages"] = r.stdout

    out = drive([M_colon, b'(buffer-name (current-buffer))', RET], path,
                settle=2.0, config=cfg, during=during)

    if "INIT-RAN" not in answer.get("messages", ""):
        problems.append(
            "an init file calling `message' with no import did not run it: %r"
            % answer.get("messages"))
    # M-:'s answer is echoed in the echo area and logged by `message'.
    # The typed expression is drawn piecewise in the raw stream, so read
    # the result from the reconstructed screen (and the log).
    screen = screen_of(out)
    if ("pty-check-imports.txt" not in screen
            and "pty-check-imports.txt" not in answer.get("messages", "")
            and "pty-check-imports.txt" not in out):
        problems.append("M-: did not evaluate an expression against the editor's "
                        "names; screen: %r" % out[-300:])

    # and a file that leaves the editor out leaves it out
    open(os.path.join(cfg, "schemacs", "imports.scm"), "w").write("(import (scheme base))\n")
    out = drive([M_colon, b"(procedure? find-file)", RET], path,
                settle=2.0, config=cfg)
    if "Unbound variable" not in out:
        problems.append("an imports.scm that does not name the editor still had "
                        "`find-file': %r" % out[-300:])

    for k, v in saved.items():
        if v is None:
            os.environ.pop(k, None)
        else:
            os.environ[k] = v
    shutil.rmtree(cfg, ignore_errors=True)
    return problems


def check_load_theme():
    """`M-x load-theme wombat` loads the stocked theme.

    Two bugs met here, and the second is why this check exists. The
    commands were plain definitions, so `M-x` could not find them; and the
    safety gate refused every theme not on `custom-safe-themes`, whose
    default in Emacs is `(default)` - "any theme in the built-in themes
    directory" - where this port defaulted to the empty list and had no
    `default` branch at all. A stock theme answered "Unable to load theme"
    and the message ended at a backquote, because Guile's `error` does not
    format its arguments the way Emacs's does.

    Two things are asserted: the editor's state through the back door (the
    enabled list after the prompt, which is exact where a screenshot of a
    dark background is not), and the colour of the file name typed at a
    `C-x C-f' prompt afterwards - the echo area's input used to be drawn
    with no face at all, so a dark theme left it black while everything
    around it followed the theme.
    """
    problems = []
    M_x = b"\x1b" + b"x"
    instance = "pty-check-theme"
    path = "/tmp/pty-check-theme.txt"
    open(path, "w").write("theme\n")

    saved = {k: os.environ.get(k)
             for k in ("SCHEMACS_REPL", "SCHEMACS_INSTANCE", "XDG_RUNTIME_DIR")}
    os.environ["SCHEMACS_REPL"] = "1"
    os.environ["SCHEMACS_INSTANCE"] = instance
    os.environ["XDG_RUNTIME_DIR"] = tempfile.mkdtemp(prefix="schemacs-theme-rt-")

    answer = {}

    def during():
        r = subprocess.run(
            ["repl", "-e",
             "(list (command? load-theme) (*custom-enabled-themes*)"
             " (face-attribute (quote default) (quote :background)))",
             instance],
            capture_output=True, text=True, timeout=90)
        answer["state"] = r.stdout + r.stderr

    try:
        # A 256-colour terminal, because wombat's specs say
        # `(min-colors 89)': on the harness's usual 8-colour xterm the
        # spec does not match and `face-attribute` answers `unspecified`,
        # exactly as Emacs does there. The check is that the theme loads
        # and *applies*, so it needs a display the spec matches.
        #
        # **And the file name typed at a prompt is asserted in colour.**
        # The echo area's input was drawn with "no face" (`#f'), which on
        # a terminal is the terminal's own colours - black there - so a
        # dark theme left the typed name unreadable while the prompt and
        # the buffer around it followed the theme. The default face is
        # `#f6f3e8` on `#242424`, which xterm's 256 colours quantize to
        # 255 on 235.
        # **Two theme loads, in one run**, because the second is what
        # broke: `face-spec-recalc' stopped at the first matching
        # `theme-face' record, so the *earliest* theme won and a later
        # `load-theme' did nothing to a face an earlier theme had set.
        # Wombat's background is #242424 and tsdh-light's is white, so a
        # second load that does nothing is visible in the state below.
        out = drive([M_x, b"load-theme", RET, b"wombat", RET,
                     C_x, C_f, b"abc", C_g,
                     M_x, b"load-theme", RET, b"tsdh-light", RET],
                    path, settle=2.5, during=during, term="xterm-256color")
    finally:
        for k, v in saved.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v

    state = answer.get("state", "")
    # Partial redraws append the typed characters one at a time, so the
    # whole `/tmp/abc` is not one face run in the byte stream; each
    # typed character carries the theme's default face attributes.
    theme_face = "\x1b[38;5;255m\x1b[48;5;235m"
    if not all(theme_face + ch in out for ch in "abc"):
        problems.append(
            "the file name typed at the prompt is not drawn in the "
            "theme's default face (white on #242424): %r"
            % [row for row in out.split("\n") if "abc" in row][-2:])
    if "Unable to load theme" in out:
        problems.append("M-x load-theme wombat refused a stock theme: %r"
                        % [row for row in out.split("\n")
                           if "Unable" in row])
    if "(#t (tsdh-light wombat) \"white\")" not in state:
        problems.append(
            "two M-x load-theme calls did not leave tsdh-light in charge "
            "of the default face; the editor answered %r; screen %r"
            % (state.strip()[-300:], out[-200:]))
    return problems


def check_disabled_command():
    """`C-x n n` asks first, and the prompt's answers do what they say.

    `narrow-to-region` carries `(put 'narrow-to-region 'disabled t)`
    (`bindings.el:1111`), and `command.scm`'s `run-command` - Emacs's
    `command-execute` - hands a disabled command to `novice.el`'s
    `disabled-command-function`, which asks "Use this command?" with one
    keypress for the answer. `n` refuses and nothing happens; SPC runs
    it once; `!` runs it and turns the questions off for the session.
    """
    path = "/tmp/pty-check-disabled.txt"
    open(path, "w").write("alpha\nbravo\ncharlie\ndelta\n")
    problems = []
    C_SPC = b"\x00"
    C_N = b"\x0e"
    # n: refused. The buffer is not narrowed, so "charlie" - outside the
    # region [1, line-3 start) - is still drawn.
    out = drive([C_x + C_f, C_a, C_k, path.encode(), RET,
                 C_SPC, C_N, C_N, C_x + b"nn",
                 WAIT(b"Use this command?"), b"n"],
                path)
    screen = screen_of(out)
    if "only once" not in out:
        problems.append("the disabled command's prompt never came up "
                        "(no choices text on the screen)")
    elif "charlie" not in screen:
        problems.append("after answering n the buffer was narrowed anyway")
    # SPC: run once - the region is narrowed, so "charlie" is gone.
    out = drive([C_x + C_f, C_a, C_k, path.encode(), RET,
                 C_SPC, C_N, C_N, C_x + b"nn",
                 WAIT(b"Use this command?"), b" "],
                path)
    screen = screen_of(out)
    if "charlie" in screen:
        problems.append("after SPC the command did not run: a line "
                        "outside the region is still drawn")
    # !: enable for the session; the next C-x n n runs with no question.
    out = drive([C_x + C_f, C_a, C_k, path.encode(), RET,
                 C_SPC, C_N, C_N, C_x + b"nn",
                 WAIT(b"Use this command?"), b"!",
                 C_x + b"nn"],
                path)
    screen = screen_of(out)
    if "charlie" in screen:
        problems.append("after ! the command did not run")
    return problems


def check_completion_scroll():
    """The completions window scrolls, as GNU Emacs's does.

    Two behaviours, both from `minibuffer.el':

      * `completion--in-region-1` (`:1761`): TAB repeated with the
        minibuffer unchanged scrolls the completions window one screen,
        and once the list's end is in view the next TAB goes back to the
        top. Emacs keeps the window in `minibuffer-scroll-window` and
        asks `pos-visible-in-window-p` whether the end is on the screen.
      * `with-minibuffer-completions-window` (`:5334`) and
        `minibuffer-next-completion`: `M-<down>` moves point through the
        candidates with the completions window selected, so redisplay
        keeps the selected candidate visible. Ours moved the selection
        and left the window where it was, so the highlight walked off
        the bottom of the list.

    A small terminal is used on purpose: 32 candidates (fifteen pairs of
    files plus `../` and `./`) in a 10x40 window are two screens, so both
    behaviours fit in a handful of keys.
    """
    problems = []
    directory = "/tmp/pty-check-completion-scroll"
    os.makedirs(directory, exist_ok=True)
    for i in range(15):
        for prefix in ("aa", "bb"):
            open(os.path.join(directory, "%s%02d.txt" % (prefix, i)),
                 "w").write("x\n")
    path = os.path.join(directory, "aa00.txt")
    find = [C_x + C_f, C_a, C_k, directory.encode() + b"/"]

    state_expr = (
        '(let ((w (car (filter (lambda (x) (equal? (buffer-name '
        '(window-buffer x)) "*Completions*")) (window-list))))) '
        '(and w (list (window-start w) (window-end w) (window-point w))))')

    saved = {k: os.environ.get(k)
             for k in ("SCHEMACS_REPL", "SCHEMACS_INSTANCE", "XDG_RUNTIME_DIR")}
    os.environ["SCHEMACS_REPL"] = "1"

    import re as _re

    def observe(keys, name, gap=None):
        os.environ["SCHEMACS_INSTANCE"] = name
        os.environ["XDG_RUNTIME_DIR"] = tempfile.mkdtemp(
            prefix="schemacs-scroll-rt-")
        answer = {}

        def during():
            # A client that loses the door's one-session race (or a
            # wedged editor) must record a problem, not abort the
            # battery - `drive` cannot catch what a check's own
            # subprocess call raises.
            try:
                r = subprocess.run(["repl", "-e", state_expr, name],
                                   capture_output=True, text=True, timeout=90)
                answer["state"] = r.stdout + r.stderr
            except subprocess.TimeoutExpired:
                answer["state"] = "<repl timeout>"

        drive([("resize", 10, 40)] + find + keys, path, settle=2.5,
              during=during, gap=gap)
        m = _re.search(r"\((\d+) (\d+) (\d+)\)", answer.get("state", ""))
        return tuple(int(x) for x in m.groups()) if m else None

    # **The rule, not a count.** One TAB scrolls the window a *screen* -
    # `(scroll-up)`, `window_scroll` - so how many TABs it takes to reach
    # the end depends on the rows each line occupies, and a count pins
    # the arithmetic of the day rather than Emacs's rule: "once the end
    # is in view the next TAB goes back to the top".
    try:
        states = {k: observe([b"\t"] * k, "pty-check-scroll-%d" % k)
                  for k in range(1, 13)}
        # **32 candidates, not 30**: the fifteen pairs of files plus
        # `../` and `./`, which `file-name-all-completions` includes for
        # an empty name - Emacs 31.1 shows them too (measured). So 32
        # M-<down>s reach the last one and the 33rd wraps to the first -
        # `completion-auto-wrap` (`simple.el:10169') is t by default,
        # which is why Emacs' own `M-<down>` comes back to the top.
        mdown = observe([b"\t", b"\t"] + [M_DOWN] * 32,
                        "pty-check-scroll-down", gap=0.12)
        wrapped = observe([b"\t", b"\t"] + [M_DOWN] * 33,
                          "pty-check-scroll-wrap", gap=0.12)
    finally:
        for k, v in saved.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v

    # a TAB from the top scrolls; the first TAB *after* the end is in
    # view returns to the top of the list.
    reset = None
    for k in range(3, 13):
        st = states.get(k)
        if st and st[0] == 1:
            reset = k
            break
    if states.get(2) is None or states[2][0] != 1:
        problems.append("after two TABs the completions window is not at the "
                        "top of the list: %r" % (states.get(2),))
    if reset is None:
        problems.append("TAB kept scrolling past the end instead of going "
                        "back to the top: %r"
                        % {k: v for k, v in states.items() if v})
    else:
        before = states.get(reset - 1)
        if before is None or before[0] <= 1:
            problems.append("the window never scrolled before returning to "
                            "the top: %r" % (before,))
    if mdown is None:
        problems.append("M-<down> left no completions window state behind")
    else:
        start, end, point = mdown
        if start <= 1:
            problems.append("M-<down> 30 times did not scroll the completions "
                            "window: %r" % (mdown,))
        if not (start <= point <= end):
            problems.append("M-<down> moved the selection out of the window: "
                            "start %d, end %d, point %d" % mdown)
    if wrapped is None:
        problems.append("the wrapping M-<down> left no window state behind")
    else:
        start2, end2, point2 = wrapped
        if mdown is not None and point2 >= mdown[2]:
            problems.append("M-<down> past the last candidate did not wrap to "
                            "the first: point %d, was %d at the last one"
                            % (point2, mdown[2]))
        if not (start2 <= point2 <= end2):
            problems.append("after the wrap the selection is out of the "
                            "completions window: start %d, end %d, point %d"
                            % wrapped)
        if mdown is not None and start2 >= mdown[0]:
            problems.append("the completions window did not scroll back up "
                            "after the wrap: start %d, was %d"
                            % (start2, mdown[0]))
    return problems


def check_delete_frame():
    """`C-x 5 0' - `delete-frame' - is a command, and the key reaches it.

    `delete-frame' and `delete-other-frames' are registered with
    `register-command!' rather than written as `define-command's, because
    their Emacs shape has `&optional' arguments (`frame.c:3150',
    `frame.el:3224'), and the spec that went in was

        (register-command! delete-frame (list (*current-frame*) #f))

    **SPEC is an *expression* - a form the dispatcher evaluates at the
    keypress to produce the argument list - and `(list ...)' is a *call*.**
    So what was registered was the list of *values*, `(#f #f)`: it was
    built as the library loaded, when there was no frame yet. At the
    keypress the dispatcher evaluated `(#f #f)' and so applied `#f', and

        C-x 5 0  ->  Wrong type to apply: #f

    was all the key could ever answer - `C-x 5 1' likewise. Emacs's specs
    are `(interactive "")' and `(interactive "i\\nP")', both of which pass
    the frame as *nothing*; `#f' is this dispatcher's spelling of that.

    A terminal has one frame, so the key's answer here is Emacs's refusal
    rather than a deletion - which is the assertion because it is only
    reachable *through* the interactive spec. The unit tests all call
    `delete-frame' directly and so never took this path; that is the gap
    this check exists for.
    """
    problems = []
    path = "/tmp/pty-check-frame.txt"
    open(path, "w").write("frame\n")
    out = drive([C_x + b"50"], path)
    if "Wrong type to apply" in out:
        problems.append("C-x 5 0 applied #f - the spec is a call, not an "
                        "expression: %r" % out[-200:])
    if "Attempt to delete the sole visible or iconified frame" not in out:
        problems.append("C-x 5 0 did not give Emacs's sole-frame message: %r"
                        % out[-200:])
    # and the sibling, which had the same spec
    out = drive([C_x + b"51"], path)
    if "Wrong type to apply" in out:
        problems.append("C-x 5 1 applied #f: %r" % out[-200:])
    return problems


def check_abbreviate():
    """`~' for the home directory, in the file prompt and the buffer list.

    `abbreviate-file-name' is GNU Emacs's `files.el:2298', and two of its
    callers are user-visible:

      * `read-file-name-default' abbreviates the directory it puts in the
        minibuffer (`minibuffer.el:4085'), so a `C-x C-f' under your home
        directory prompts `Find file: ~/...' and not the full path;
      * `Buffer-menu--pretty-file-name' (`buff-menu.el:890') abbreviates
        the File column of `C-x C-b', which is how a list of files under
        your home reads.

    The home directory is the one thing this cannot fake, so the file is
    made *under* it - in a temp directory, which is removed again - rather
    than assuming the tree is checked out there.
    """
    home = os.path.expanduser("~")
    problems = []
    if not (home and os.path.isdir(home) and os.access(home, os.W_OK)):
        return ["no writable home directory (%r) to test against" % home]
    # A short name, because the buffer list's File column is 31 columns
    # wide: a longer one wraps mid-name and no single row holds it.
    where = tempfile.mkdtemp(prefix="sc-", dir=home)
    try:
        path = os.path.join(where, "visited.txt")
        open(path, "w").write("VISITED-ONE\n")
        # what Emacs would draw: the path with the home directory as `~'
        short = "~" + path[len(home):]
        shortdir = "~" + os.path.dirname(path)[len(home):] + "/"

        out = drive([C_x + C_f], path)
        if shortdir not in out:
            problems.append("C-x C-f prompted without the abbreviated "
                            "directory %r: %r" % (shortdir, out[-300:]))

        out = drive([C_x + b"\x02"], path)          # C-x C-b
        if short not in screen_of(out):
            problems.append("the buffer list does not show %r in its File "
                            "column: %r" % (short, screen_of(out)[-400:]))

        # **And completion must work *in* the abbreviated prompt.** This
        # is the half the check was missing, and the bug it let through:
        # the table that completes a file name resolved the directory it
        # was handed with `(string-append (default-directory) specdir)'
        # and never expanded it, so the `~/...' this very prompt now puts
        # in the minibuffer became a *relative* path, `directory-entries'
        # raised "No such file or directory", and TAB did nothing. The
        # name completed here is made by the check, so what it proves is
        # about the prompt and not about the tree's contents.
        open(os.path.join(where, "completed-by-tab.txt"), "w").write("x\n")
        out = drive([C_x + C_f, WAIT(b"Find file: "), b"completed-by-",
                     TAB], path)
        if not re.search(r"completed-by-tab\.txt", screen_of(out)):
            problems.append("TAB in a prompt holding %r did not complete a "
                            "name in it: %r" % (shortdir, out[-300:]))
    finally:
        shutil.rmtree(where, ignore_errors=True)
    return problems


def check_what_cursor():
    """C-x = prints where point is, and the character it is on.

    Emacs's `what-cursor-position' answers in the echo area: the
    character, its code in decimal, octal and hex, the one-based point,
    the buffer size, the percentage through, and the column.
    """
    path = "/tmp/pty-check-wcp.txt"
    open(path, "w").write("hello world\n")
    problems = []
    # point at end of buffer: C-a, then twelve C-f's past every
    # character of "hello world\n" - the (EOB) message, whose point is
    # one past the last character, as Emacs's formula makes it
    out = drive([C_x + C_f, path.encode(), RET, C_a] + [C_f] * 12 +
                [C_x + b"="], path)
    if "point=13 of 12 (EOB) column=0" not in out:
        problems.append("C-x = at end of buffer did not report the EOB "
                        "message as Emacs's formula gives it")
    out = drive([C_x + C_f, path.encode(), RET, C_a, C_f, C_f, C_x + b"="],
                path)
    if "Char: l (108, #o154, #x6c) point=3 of 12 (17%) column=2" not in out:
        problems.append("C-x = on the second l did not report "
                        "`Char: l (108, #o154, #x6c) point=3 of 12 (17%) "
                        "column=2'")
    return problems


def check_goto_line():
    """M-g g reads a line number and point goes to its start.

    A numeric prefix argument IS the line (`C-u 3 M-g g'), and without
    one the line is read from the minibuffer, which offers the line
    point is on as the default - so bare RET goes to the line point is
    already on, and typing 3 goes to the start of the third line.
    """
    path = "/tmp/pty-check-goto.txt"
    open(path, "w").write("alpha\nbravo\ncharlie\n")
    problems = []
    C_u = b"\x15"
    # the prompt: M-g g, type 3, RET - point lands on the third line,
    # which the mode line's L3 says
    out = drive([C_x + C_f, path.encode(), RET,
                 b"\x1b", b"g", b"g", b"3", RET], path)
    screen = screen_of(out)
    mode = [r for r in screen.split("\n") if MODE_LINE_RE.search(r)]
    if not mode or not mode_line_has_line(mode[-1], 3):
        problems.append("M-g g 3 RET did not put point on the third line "
                        "(mode line: %r)" % (mode[-1][:40] if mode else None,))
    if "Mark set" not in out:
        problems.append("M-g g did not leave the mark where point was")
    # the prefix argument: C-u 2 M-g g - the line IS the argument
    out = drive([C_x + C_f, path.encode(), RET, C_u, b"2",
                 b"\x1b", b"g", b"g"], path)
    screen = screen_of(out)
    mode = [r for r in screen.split("\n") if MODE_LINE_RE.search(r)]
    if not mode or not mode_line_has_line(mode[-1], 2):
        problems.append("C-u 2 M-g g did not put point on the second line "
                        "(mode line: %r)" % (mode[-1][:40] if mode else None,))
    return problems


def check_coding_roundtrip():
    """A file whose bytes no charset can read is not destroyed by opening it.

    `caf\xe9 na\xefve' in Latin-1 declares nothing, so it is read as UTF-8,
    which cannot read `233' - and Emacs does not fail on that: the byte
    becomes an eight-bit character above `MAX_5_BYTE_CHAR' and the scan
    carries on.  What matters is the *bytes on disk* after a save: this file
    used to come back as `EF BF BD' (U+FFFD) twice, so merely visiting and
    saving it destroyed it.

    The key path is the point: the check drives `C-x C-s' through the real
    command loop rather than calling `save-buffer', so what it proves is
    that the editor's own save path carries the coding system.
    """
    path = "/tmp/pty-check-latin1.txt"
    original = b"caf\xe9 na\xefve\n"
    with open(path, "wb") as port:
        port.write(original)
    problems = []
    # the detector reads it as Latin-1, so the screen shows the letters
    # themselves and not a byte character standing in for each
    screen = screen_of(drive([], path))
    if "caf\u00e9 na\u00efve" not in screen:
        problems.append("a Latin-1 file did not display as Latin-1: %r"
                        % [row for row in screen.split("\n") if "caf" in row])
    # a change and a save, so the file is really written
    drive([b"X", C_x + C_s, C_x + C_c], path)
    with open(path, "rb") as port:
        written = port.read()
    if written != b"X" + original:
        problems.append("the Latin-1 bytes did not survive: %r" % written)
    # **the four lines of the `encoding-test-files' fixture reach the
    # terminal as themselves** - including `U+10400' (Deseret), which is
    # in the supplementary plane and is the character the GTK front end
    # could not draw. On a terminal it is the *terminal's* font stack that
    # answers, so this pins the bytes and not the glyph.
    fixture = "/home/chris/GITE/encoding-test-files/utf8.txt"
    if os.path.exists(fixture):
        screen = screen_of(drive([], fixture))
        for line in ("premi\u00e8re is first",
                     "premie\u0300re is slightly different",
                     "\u041a\u0438\u0440\u0438\u043b\u043b\u0438\u0446\u0430 is Cyrillic",
                     "\U00010400 am Deseret"):
            if line not in screen:
                problems.append("the fixture line %r did not reach the screen"
                                % line)
    # a CRLF file keeps its carriage returns, and the mode line says (DOS)
    crlf = "/tmp/pty-check-crlf.txt"
    with open(crlf, "wb") as port:
        port.write(b"one\r\ntwo\r\n")
    screen = screen_of(drive([], crlf))
    if "(DOS)" not in screen:
        problems.append("a CRLF file's mode line did not say (DOS)")
    return problems


def check_set_coding_system():
    """`C-x RET f` and `C-x RET c` decide how a save is written.

    Both are Emacs's own commands on `mule-keymap' (`mule-cmds.el`), which
    `C-x RET` is bound to - RET and `C-m` being one key, as in Emacs.

    The two are different commands with the same effect on one save:
    `C-x RET f` sets the *buffer's* coding system, so the buffer's mode
    line and every later save use it; `C-x RET c` sets it for the one
    following command and leaves the buffer alone.  Both are checked here
    by what lands on disk: the text is UTF-8 in the buffer either way, and
    what must change is the bytes.

    The prompt starts with the buffer's current coding system as its
    default, so `C-a C-k` clears it before the name is typed - the same
    thing the other prompting checks do.
    """
    problems = []
    e_acute = "\u00e9"                       # one character, two UTF-8 bytes
    # `C-x RET f': set the buffer's coding system, then save
    path = "/tmp/pty-check-coding-f.txt"
    with open(path, "w", encoding="utf-8") as port:
        port.write("caf" + e_acute + "\n")
    drive([C_x + RET, b"f", C_a, C_k, b"iso-latin-1", RET, C_x + C_s, C_x + C_c],
          path)
    with open(path, "rb") as port:
        written = port.read()
    if written != b"caf\xe9\n":
        problems.append("C-x RET f did not write Latin-1: %r" % written)
    # `C-x RET c': the coding system applies to the next command only
    path = "/tmp/pty-check-coding-c.txt"
    with open(path, "w", encoding="utf-8") as port:
        port.write("caf" + e_acute + "\n")
    drive([C_x + RET, b"c", C_a, C_k, b"iso-latin-1", RET,
           C_x + C_s, C_x + C_c], path)
    with open(path, "rb") as port:
        written = port.read()
    if written != b"caf\xe9\n":
        problems.append("C-x RET c did not write Latin-1: %r" % written)
    return problems


def check_write_file():
    """C-x C-w writes the buffer under a new name.

    The prompt is `Write file: ', the answer names the file, the buffer
    visits it from then on (the mode line says so), and the file is on
    disk with the buffer's text.
    """
    path = "/tmp/pty-check-wf-src.txt"
    open(path, "w").write("written by write-file\n")
    target = "/tmp/pty-check-wf-dst.txt"
    C_w = b"\x17"
    problems = []
    try:
        os.unlink(target)
    except OSError:
        pass
    # C-a C-k kills the directory the prompt starts with, the way the
    # other prompting checks do before they type an absolute path
    out = drive([C_x + C_f, path.encode(), RET,
                 C_x + C_w, C_a, C_k, target.encode(), RET], path)
    if "Wrote /tmp/pty-check-wf-dst.txt" not in out:
        problems.append("C-x C-w did not say `Wrote ...' for the new file")
    if not os.path.exists(target):
        problems.append("C-x C-w did not create the file it was given")
    else:
        with open(target) as port:
            if port.read() != "written by write-file\n":
                problems.append("the file C-x C-w wrote does not hold the "
                                "buffer's text")
    screen = screen_of(out)
    if "pty-check-wf-dst.txt" not in screen:
        problems.append("the mode line does not name the file the buffer "
                        "was written to")
    return problems


def check_recenter():
    """C-l puts the line point is on in the middle of the window.

    `recenter' sets the window's start to the line half a window above
    point's, which is what the redraw shows: on a 23-row window, the
    line point is on is row 11 (zero-based) after C-l.
    """
    lines = "".join("line %02d\n" % n for n in range(1, 41))
    path = "/tmp/pty-check-recenter.txt"
    C_l = b"\x0c"
    open(path, "w").write(lines)
    problems = []
    # to the last line, then C-l: point's line is centred
    out = drive([C_x + C_f, path.encode(), RET,
                 b"\x1b", b">", C_f, C_l], path)
    screen = screen_of(out)
    rows = screen.split("\n")
    # find the row that point is on - the cursor row - and check it is
    # around the middle: the mode line is the last row, the text rows
    # are 1..22, so the centre is row 11 or 12
    pointed = [n for n, r in enumerate(rows) if "line 40" in r]
    if not pointed:
        problems.append("after M-> C-l the line point is on is not on the "
                        "screen at all")
    elif not (8 <= pointed[0] <= 14):
        problems.append("after M-> C-l the line point is on is row %d of "
                        "the screen, expected around the middle (11)"
                        % pointed[0])
    return problems


def check_osc52():
    """The cut reaches the terminal as OSC 52, which is the clipboard.

    An xterm that reported version 370 - which this harness answers the
    Secondary Device Attributes query with - is one that Emacs 31 turns
    `xterm--set-selection' on for, so `kill-new' -> `gui-select-text'
    ends at the tty: `\\e]52;c;<base64>\\a' goes out and the terminal
    sets its own clipboard. What is *not* sent is a read query - the
    `xterm--get-selection' side is opt-in, because a terminal that does
    not answer it would make every `C-y' wait out the two-second
    timeout.
    """
    path = "/tmp/pty-check-osc52.txt"
    open(path, "w").write("hello world\n")
    problems = []
    C_SPC = b"\x00"
    C_w = b"\x17"
    out = drive([C_x + C_f, path.encode(), RET, C_a, C_SPC, C_f, C_f, C_w],
                path)
    want = b"\x1b]52;c;" + base64.b64encode(b"he") + b"\x07"
    if want not in out.encode("utf-8", "replace"):
        problems.append("C-w did not send the region as OSC 52 "
                        "(no \\e]52;c;aGU=\\a in the output)")
    if b"\x1b]52;c;?" in out.encode("utf-8", "replace"):
        problems.append("the editor queried the terminal for the selection "
                        "(\\e]52;c;?) - the read side is meant to be opt-in")
    return problems


def check_kill_ring():
    """The region commands and the kill ring, as a screen shows them.

    `C-SPC` sets the mark, motion makes a region, `C-w` cuts it and `C-y`
    puts it back; `M-w` copies instead, so the text stays; and `M-y` after
    a yank replaces what was yanked with the kill before it. The ring
    itself is unit-tested - what is here is that the keys reach it.
    """
    path = "/tmp/pty-check-kill.txt"
    open(path, "w").write("hello world\n")
    problems = []
    find = [C_x + C_f, C_a, C_k]
    C_SPC = b"\x00"
    C_w = b"\x17"
    C_y = b"\x19"
    M_w = b"\x1bw"
    M_y = b"\x1by"
    C_e = b"\x05"

    # C-SPC, two characters of motion, C-w: "he" is cut and C-y puts it
    # back where point is - which is the beginning, since killing the
    # region leaves point at its start.
    screen = screen_of(drive(find + [path.encode(), RET, C_SPC, C_f, C_f,
                                     C_w, C_y], path))
    if "hello world" not in screen:
        problems.append("C-SPC then motion then C-w then C-y did not leave "
                        "the line as it was")

    # M-w copies: the text stays, and the copy can be pasted later.
    screen = screen_of(drive(find + [path.encode(), RET, C_SPC, C_f, C_f,
                                     M_w, C_e, C_y], path))
    if "hello worldhe" not in screen:
        problems.append("M-w did not copy the region to the kill ring")

    # C-k kills the line and C-y brings it back.
    screen = screen_of(drive(find + [path.encode(), RET, C_k, C_y], path))
    if "hello world" not in screen:
        problems.append("C-k then C-y did not restore the line")

    # M-y after anything that is not a yank says so, in Emacs's words -
    # the older `yank-pop' behaviour, since Emacs 31's reads the ring in
    # the minibuffer.
    screen = screen_of(drive(find + [path.encode(), RET, C_k, M_y], path))
    if "Previous command was not a yank" not in screen:
        problems.append("M-y after a kill did not say the previous command "
                        "was not a yank")

    # The ring is a ring: C-y then a run of M-y goes round it, and the
    # older version here stopped after the first M-y with "Previous
    # command was not a yank" - because `yank-pop' had not said `yank'
    # was the command behind it.
    # M-y after a yank keeps going round the ring - `yank-pop' leaves
    # `yank' as the command behind it, so the next M-y still follows a
    # yank. Which entry a rotation lands on is arithmetic and is
    # unit-tested; what is driven here is the two-key sequence itself,
    # because a long key run is flaky through the pty in a way the
    # command loop is not.
    # Two M-y's, not one: the find-file prompt prefill is part of the
    # ring now - the C-k in the prompt killed the default directory -
    # and the first M-y correctly rotates to it ("/tmp/"), so reaching
    # the line kill is a second rotation, which is Emacs's ring doing
    # what it does.
    screen = screen_of(drive(find + [path.encode(), RET, C_k, C_y,
                                     M_y, M_y], path))
    if "Previous command was not a yank" in screen:
        problems.append("M-y was not seen as following a yank")
    if "hello world" not in screen:
        problems.append("M-y did not bring the text back")
    return problems


def check_split():
    """C-x 3 makes two windows side by side; C-x 0 puts one back.

    The window commands are geometry, and geometry is exactly what a unit
    test can check and a terminal can still get wrong - the mode line of a
    two-window frame is two mode lines on one row, and the vertical border
    between them belongs to the window on the left.
    """
    # a short name: the mode line pads the buffer name to 12 columns. A
    # longer one runs past the field (no truncation - the window edge is
    # what cuts it), which is why this counts a name that fits
    path = "/tmp/split.txt"
    open(path, "w").write("hello\n")
    name = "split"

    screen = screen_of(drive([C_x + b"3"], path))
    mode = [r for r in screen.split("\n") if name in r]
    problems = []
    if not mode:
        return ["the mode line is not on the screen at all"]
    if mode[-1].count(name) != 2:
        problems.append("after C-x 3 the mode-line row names the buffer %d "
                        "times, expected 2" % mode[-1].count(name))
    border = [r for r in screen.split("\n") if "|" in r]
    if len(border) < 10:
        problems.append("after C-x 3 there are %d rows with a vertical "
                        "border, expected the window's rows" % len(border))

    screen = screen_of(drive([C_x + b"3", C_x + b"0"], path))
    mode = [r for r in screen.split("\n") if name in r]
    if mode and mode[-1].count(name) != 1:
        problems.append("after C-x 0 the mode-line row names the buffer %d "
                        "times, expected 1" % mode[-1].count(name))
    return problems


def check_scroll():
    """Open a file longer than the screen and go to its end.

    The renderer scrolls a window by setting where its display starts
    (`set!window-top-line`), so this is the check on that call - and it is
    the one that would have found it missing from the display library's
    imports. Everything else about the renderer works on a file that fits
    on the screen, which is what every other check here uses; the editor
    scrolled by reporting an unbound variable in the echo area and leaving
    the buffer where it was.
    """
    path = "/tmp/scroll.txt"
    open(path, "w").write("".join("line %d\n" % i for i in range(1, 61)))
    screen = screen_of(drive([ESC, b">"], path))       # M-> : end-of-buffer
    if "line 60" not in screen:
        return ["the last line was not scrolled into view"]
    if "line 1\n" in screen or screen.strip().startswith("line 1"):
        return ["the view did not move: line 1 is still the first row"]
    return []


def check_pagedown():
    """Page Down and Page Up reach their commands.

    `bindings.el` binds `<next>` and `<prior>` to `scroll-up-command` and
    `scroll-down-command`, and this editor binds the same. Neither did
    anything until 2026-10-06: the terminal layer's decoder could not
    read the keys at all - see `check_overwrite`, which is the Insert
    half of the same bug. This is the end-to-end check on that decode
    for a key whose effect is visible on the screen.

    The bytes are xterm's: ``\\e[6~`` for Page Down and ``\\e[5~`` for Page
    Up, which ncurses reads as `KEY_NPAGE` and `KEY_PPAGE`.
    """
    path = "/tmp/pty-check-pagedown.txt"
    open(path, "w").write("".join("line %d\n" % i for i in range(1, 61)))
    PAGE_DOWN = b"\x1b[6~"
    PAGE_UP = b"\x1b[5~"
    problems = []
    screen = screen_of(drive([C_x + C_f, path.encode(), RET, PAGE_DOWN], path))
    if "line 1\n" in screen or screen.strip().startswith("line 1"):
        problems.append("Page Down did not move the view off line 1 "
                        "(screen %r)" % screen[:300])
    # ...and back again
    screen = screen_of(drive([C_x + C_f, path.encode(), RET,
                              PAGE_DOWN, PAGE_UP], path))
    if not screen.strip().startswith("line 1"):
        problems.append("Page Up did not come back to line 1 "
                        "(screen %r)" % screen[:300])
    return problems


def check_eval_expression():
    """M-: reads a Scheme expression and echoes its value.

    GNU Emacs binds `M-:' to `eval-expression' (`simple.el'), which
    prompts `Eval: ', evaluates what is typed and puts the value in the
    echo area. The evaluator here is Scheme's `eval' rather than Emacs's
    Lisp one - the one departure - so what is typed is a Scheme
    expression.

    An expression that raises fills `*Backtrace*' instead: that is
    `eval-expression-debug-on-error' (t by default) reaching the
    debugger, whose buffer is `*Backtrace*' (`debug.el:212') and whose
    header is "Debugger entered--<kind> error: " and the error. The
    frames come from the runtime, which is what makes the port possible
    at all - Guile's `make-stack' taken *before* the unwinding.
    """
    path = "/tmp/pty-check-eval.txt"
    open(path, "w").write("hello\n")
    M_COLON = b"\x1b:"
    problems = []
    # the value goes to the echo area
    out = drive([C_x + C_f, path.encode(), RET,
                 M_COLON, b"(+ 40 2)", RET], path)
    if "42" not in out:
        problems.append("M-: (+ 40 2) did not echo 42 (screen %r)"
                        % screen_of(out)[:300])
    if "Eval: " not in out:
        problems.append("M-: did not prompt `Eval: '")
    # an integer is echoed with the octal/hex/character suffix, which is
    # `eval-expression-print-format''s
    out = drive([C_x + C_f, path.encode(), RET,
                 M_COLON, b"97", RET], path)
    if "#o141" not in out or "#x61" not in out:
        problems.append("M-: 97 did not echo the octal/hex suffix "
                        "(screen %r)" % screen_of(out)[:300])
    # an error fills *Backtrace*
    out = drive([C_x + C_f, path.encode(), RET,
                 M_COLON, b"(car (quote ()))", RET], path)
    if "Debugger entered--Scheme error:" not in out:
        problems.append("M-: on an error did not fill *Backtrace* with "
                        "the header (screen %r)" % screen_of(out)[:300])
    # ...and the buffer it fills is `special-mode''s, with the keyboard
    # (`pop-to-buffer' selects the window where `display-buffer' would
    # not have).
    #
    # **"z is undefined", not "Buffer is read-only"**: `special-mode-map`
    # carries `:suppress t`, so a printing character is remapped from
    # `self-insert-command` to `undefined` and never reaches the buffer.
    # Measured on Emacs 31.1, in a `special-mode` buffer,
    # `(key-binding (vector ?a))` is `undefined` - so the read-only error
    # is what a tree *without* `suppress-keymap` says, and this check used
    # to pin that departure.
    out = drive([C_x + C_f, path.encode(), RET,
                 M_COLON, b"(car (quote ()))", RET, b"z"], path)
    if "z is undefined" not in out:
        problems.append("typing in *Backtrace* did not say it was undefined "
                        "- the window does not have the focus, or the map "
                        "is not suppressed (screen %r)" % screen_of(out)[:300])
    if "(Debugger)" not in out:
        problems.append("*Backtrace* mode line does not say (Debugger) "
                        "(screen %r)" % screen_of(out)[:300])
    # `q' closes its window, which is `debugger-quit' -> `quit-window'
    out = drive([C_x + C_f, path.encode(), RET,
                 M_COLON, b"(car (quote ()))", RET, b"q"], path)
    if "*Backtrace*" in screen_of(out):
        problems.append("`q' in *Backtrace* did not close its window "
                        "(screen %r)" % screen_of(out)[:300])
    # the expression prompt keeps the minibuffer's own keys, so the
    # history is reachable: M-p recalls what was typed last
    out = drive([C_x + C_f, path.encode(), RET,
                 M_COLON, b"(+ 1 2)", RET,
                 M_COLON, b"\x1b", b"p"], path)
    # **Strip the attributes before looking for the expression.** The
    # prompt's parenthesized text is what `show-paren-mode' highlights
    # once the editor goes idle (the mode is on by default now), so
    # between `(` and the rest of the recalled expression the stream
    # carries a `show-paren-match' SGR run - and the literal `(+ 1 2)'
    # is no longer contiguous. The screen shows it plainly; the raw
    # stream does not. (This check failed for exactly that reason until
    # 2026-11-25, with the feature working.)
    def plain(text):
        text = re.sub(r"\x1b\[[0-9;?]*[ -/]*[@-~]", "", text)
        return re.sub(r"\x1b[()][A-Z0-9]", "", text)
    if "(+ 1 2)" not in plain(out.split("Eval: ")[-1]):
        problems.append("M-p in the expression prompt did not recall the "
                        "previous expression (screen %r)" % screen_of(out)[:300])
    return problems


def check_eval_region():
    """M-x eval-region runs the region, and says nothing when it works.

    GNU Emacs's `eval-region' is `lread.c:2420'. It evaluates the text
    between point and mark and prints *nothing* - its PRINTFLAG is nil
    for an interactive call, and the C only prints "if (printflag)".
    The text it runs is Scheme here, the same departure `M-: ' carries.

    An error is the command loop's, not the debugger's: `Feval_region'
    has no handler at all, and `eval-expression-debug-on-error' binds
    `debug-on-error' for `eval-expression' and nothing else. So a bad
    region gives the echo-area message and *no* backtrace buffer, which
    is the difference between this and `M-:'.
    """
    problems = []
    # a region that runs: point and mark over the whole buffer, then the
    # command. C-x h is `mark-whole-buffer'.
    path = "/tmp/pty-check-eval-region.txt"
    open(path, "w").write("(+ 40 2)\n")
    out = drive([C_x + C_f, path.encode(), RET, C_x, b"h", ESC, b"x",
                 b"eval-region", RET], path)
    screen = screen_of(out)
    if "42" in screen:
        problems.append("eval-region printed the value; it prints nothing "
                        "(screen %r)" % screen[:300])
    if "Debugger entered" in out:
        problems.append("eval-region on a good region showed a backtrace")
    # ...and it really ran: a region that cannot be read or evaluated
    # says so, so silence here is the command working rather than never
    # being reached
    for complaint in ("Unbound variable", "Wrong type", "not found"):
        if complaint in out:
            problems.append("eval-region on a good region reported %r - the "
                            "command did not complete (screen %r)"
                            % (complaint, screen[:300]))
    # a region that does not run: the message, and no *Backtrace*
    path = "/tmp/pty-check-eval-region-bad.txt"
    open(path, "w").write("(car (quote ()))\n")
    out = drive([C_x + C_f, path.encode(), RET, C_x, b"h", ESC, b"x",
                 b"eval-region", RET], path)
    if "Debugger entered" in out:
        problems.append("eval-region on a bad region showed a backtrace; "
                        "`eval-expression-debug-on-error' is for "
                        "`eval-expression' alone")
    if "Wrong type" not in out:
        problems.append("eval-region on a bad region did not report the "
                        "error in the echo area (screen %r)"
                        % screen_of(out)[:300])
    return problems


def check_special_mode_keys():
    """A special mode inherits `special-mode-map''s keys through its parent.

    `special-mode-map' (`simple.el:580') carries `q' -> `quit-window',
    SPC and DEL -> the scroll commands, and `<'/`>' -> beginning and end
    of buffer. A mode that *derives* from `special-mode' gets them through
    `keymap-parent'.

    Neither half worked here until 2026-10-06. The map was empty, and -
    worse and less visible - **the lookup did not follow a keymap's
    parent at all**: `keymap-lookup-binding-key' walks a map's own layers
    and stops, so `define-derived-mode''s `(set-keymap-parent CHILD-map
    (current-local-map))' and dired's parent were decorative. Filling the
    map without fixing that would have helped only a mode that *is*
    `special-mode'.

    The Buffer Menu is the special mode whose inheritance is observable
    from outside: it is shown in a window of its own, so `q' either closes
    that window or does nothing at all.
    """
    path = "/tmp/pty-check-special-mode.txt"
    open(path, "w").write("hi\n")
    problems = []
    # open the list, select its window, and ask it to quit
    out = drive([C_x + C_f, path.encode(), RET, C_x, b"\x02", C_x, b"o",
                 b"q"], path)
    screen = screen_of(out)
    if "*Buffer List*" in screen:
        problems.append("*Buffer List* is still on screen after `q'; the "
                        "Buffer Menu did not inherit `q' from "
                        "`special-mode-map' through its parent "
                        "(screen %r)" % screen[:300])
    if "qhi" in screen:
        problems.append("`q' went to the file and self-inserted, so the "
                        "Buffer Menu's map did not have it (screen %r)"
                        % screen[:300])
    return problems


def check_resize():
    """Split the frame, then make the terminal wider, narrower and taller.

    The windows have to follow the frame: GNU Emacs re-tiles them from
    `change_frame_size' every time the frame's size changes. Without that
    a window keeps the rectangle it was made with, so the vertical border
    of a `C-x 3' split stays where it was and a shrunk terminal draws the
    mode lines off the bottom of the screen.

    The border column is counted from zero, as the screen is: an 80-column
    frame split in two puts the border in column 39, the left window's
    last column - the frame's vertical border belongs to the window on its
    left, which is why the left window is 40 columns of which one is the
    border.
    """
    path = "/tmp/resize.txt"
    open(path, "w").write("hello\n")
    problems = []

    def border_column(rows, cols):
        # the frame's width, so the emulator models the terminal the editor
        # is actually drawing into - a 100-column row wrapped onto the next
        # line by an 80-column model puts the border in the wrong place
        screen = screen_of(drive([C_x + b"3", ("resize", rows, cols)], path),
                           width=cols)
        columns = [r.index("|") for r in screen.split("\n") if "|" in r]
        return max(columns) if columns else -1

    for rows, cols, want in ((24, 100, 49), (24, 60, 29), (24, 80, 39)):
        got = border_column(rows, cols)
        if got != want:
            problems.append("after resizing to %d columns the border is in "
                            "column %d, expected %d" % (cols, got, want))

    # **and the rows are as wide as the frame.** The cost model's idea of
    # the screen (`cm_cols`, `cm.h`) is what clips a row, and it used to
    # keep the width `Wcm_init` gave it at startup: measured, a frame
    # resized to 100 columns drew its mode line to column 79 and stopped,
    # so the right-hand window's mode line lost its `(Fundamental)`. Two
    # of them on the row is the whole assertion - one per window.
    # 100 columns and not 60: a window 30 columns wide clips its own mode
    # line whatever the frame does, so the second `(Fundamental)` can only
    # be missing for the reason this is about when the window is wide
    # enough to hold it.
    for cols in (100,):
        screen = screen_of(drive([C_x + b"3", ("resize", 24, cols)], path),
                           width=cols)
        wide = [r for r in screen.split("\n") if "resize.txt" in r]
        if not wide:
            problems.append("at %d columns there is no mode line" % cols)
        # **`(Text)`, not `(Fundamental)`: a `.txt` file's mode is
        # `text-mode` now (`text-mode.sld`), which is Emacs 31's answer
        # for the same file. The assertion is that *both* windows drew
        # their whole mode line.
        elif max(r.count("(Text)") for r in wide) != 2:
            problems.append(
                "at %d columns the mode line row is %r - the right-hand "
                "window's mode line is clipped"
                % (cols, max(wide, key=len)))

    # and the rows follow too: the mode line sits on the row above the echo
    # area, whatever the height is
    for rows in (40, 12):
        screen = screen_of(drive([C_x + b"3", ("resize", rows, 80)], path),
                           width=80)
        on = [i for i, r in enumerate(screen.split("\n")) if "resize.txt" in r]
        want = rows - 2
        if not on:
            problems.append("at %d rows there is no mode line on the screen"
                            % rows)
        elif max(on) != want:
            problems.append("at %d rows the mode line is on row %d, expected "
                            "%d" % (rows, max(on), want))
    return problems


def check_terminal_restored():
    """Quitting must hand the terminal back exactly as it was found.

    A terminal editor puts the tty in raw mode, takes the alternate screen
    and turns off echo; all of it has to be undone on the way out or the
    shell that comes back has no line editing and no echo. GNU Emacs does
    it in `reset_sys_modes` (`tty_out->old_tty` written back with
    `emacs_set_tty`) and `tty_reset_terminal_modes`.

    **This one check needs the pty's slave side after the editor is gone**,
    which `drive` cannot give - it closes the master - so it forks its own
    and opens the slave by name from `/proc/PID/fd/0`. The reference is a
    fresh pty's own termios, which is what a program started from a shell
    inherits.

    Three things measured here, each of which has been wrong:

    * `C-x C-c` must *exit* rather than be killed - it died of SIGINT while
      `c_cc[VINTR]` was still `^C`, and a process killed by a signal runs no
      cleanup at all;
    * the termios afterwards must be the one the editor found;
    * and the alternate screen must be left (`te`), so the shell's own
      screen comes back rather than the editor's last frame.
    """
    import termios as _termios

    path = "/tmp/pty-check-restore.txt"
    open(path, "w").write("hello\n")

    ref_master, ref_slave = pty.openpty()
    default = _termios.tcgetattr(ref_slave)
    os.close(ref_master)
    os.close(ref_slave)

    pid, fd = pty.fork()
    if pid == 0:
        os.environ["GUILE_WARN_DEPRECATED"] = "no"
        os.environ["XDG_CONFIG_HOME"] = TEST_CONFIG_HOME
        os.environ["TERM"] = "xterm"
        os.environ["COLORTERM"] = ""
        os.chdir(REPO)
        os.execv(os.path.join(REPO, "bin", "se"),
                 [os.path.join(REPO, "bin", "se"), path])

    answers = {b"\x1b[>0c": b"\x1b[>41;370;0c",
               b"\x1b]11;?\x1b\\": b"\x1b]11;rgb:0000/0000/0000\x1b\\",
               b"\x1b]10;?\x1b\\": b"\x1b]10;rgb:ffff/ffff/ffff\x1b\\"}
    answered = set()
    out = b""

    def drain(timeout):
        nonlocal out
        got = 0
        while select.select([fd], [], [], timeout)[0]:
            try:
                data = os.read(fd, 65536)
            except OSError:
                return got
            out += data
            got += len(data)
            for q, a in answers.items():
                if q in out and q not in answered:
                    answered.add(q)
                    os.write(fd, a)
        return got

    # wait for the first draw, as `drive` does - with its *floor*: a quiet
    # terminal is not the same as a loaded one, and quitting into a terminal
    # that is not yet raw is what this check is about
    floor = time.time() + 2.0
    while time.time() < floor:
        drain(0.05)
    quiet, deadline = 0.0, time.time() + SETTLE_MAX
    while time.time() < deadline and quiet < QUIET:
        quiet = 0.0 if drain(0.05) else quiet + 0.05

    # the editor's own terminal, held open by this process so the pty
    # outlives it
    slave = None
    for _ in range(100):
        try:
            link = os.readlink("/proc/%d/fd/0" % pid)
            if link.startswith("/dev/pts/"):
                slave = os.open(link, os.O_RDWR | os.O_NOCTTY)
                break
        except OSError:
            pass
        time.sleep(0.05)
    if slave is None:
        os.kill(pid, signal.SIGKILL)
        os.waitpid(pid, 0)
        return ["the editor is not on a pty (no /dev/pts on its fd 0)"]

    problems = []
    during = _termios.tcgetattr(slave)
    if during == default:
        problems.append("the editor never put the terminal in raw mode")

    os.write(fd, C_x + C_c)
    status = None
    deadline = time.time() + KEY_MAX
    while time.time() < deadline:
        drain(0.1)
        w, s = os.waitpid(pid, os.WNOHANG)
        if w == pid:
            status = s
            break
    if status is None:
        os.kill(pid, signal.SIGKILL)
        os.waitpid(pid, 0)
        problems.append("C-x C-c did not exit the editor")
    else:
        if os.WIFSIGNALED(status):
            problems.append("C-x C-c killed the editor with signal %d - a "
                            "process killed by a signal runs no cleanup"
                            % os.WTERMSIG(status))
        after = _termios.tcgetattr(slave)
        if after != default:
            names = ("iflag", "oflag", "cflag", "lflag", "ispeed", "ospeed",
                     "cc", "ospeed-b")
            wrong = [names[i] if i < len(names) else "field %d" % i
                     for i, (a, b) in enumerate(zip(after, default)) if a != b]
            problems.append("the terminal was not given back: %s differ(s) "
                            "from what the editor found"
                            % ", ".join(wrong))
    os.close(slave)
    if b"\x1b[?1049l" not in out:
        problems.append("the alternate screen was not left (`te` never sent)")
    return problems


def check_quit_during_burst():
    """C-g behind a burst of keys is reported, and the editor keeps running.

    The terminal turns C-g into SIGINT - `init_sys_modes` makes it VINTR -
    and the line discipline raises it the moment the byte arrives, so a C-g
    that lands behind a burst of keys (holding an arrow down) sets
    `quit-flag` while the keys are still queued. The quit is then raised by
    the read's own `maybe-quit`, which is *inside* the command loop's error
    guard.

    GNU Emacs's `command_loop_2` (`keyboard.c:1159`) is

        do val = internal_condition_case (command_loop_1, handlers, cmd_error);
        while (!NILP (val));

    - the loop is *outside* the guard, so `cmd_error` reports the quit and
    the loop goes on. This tree had the loop as the last form of the
    guarded body, so the handler's own value - the "Quit" message - became
    the value of the iteration and the loop *returned*: measured, holding
    Down in Dired and pressing C-g exited the editor with status 0 and no
    message at all.

    The observable is that the editor still answers afterwards: M-x must
    put its prompt up. A dead editor draws nothing, and `drive` would have
    had nowhere to send the keys.
    """
    import os as _os
    import re as _re

    d = "/tmp/pty-check-burst"
    _os.makedirs(d, exist_ok=True)
    for i in range(30):
        with open(_os.path.join(d, "f%02d.txt" % i), "w") as out:
            out.write("%d\n" % i)

    def plain(text):
        return _re.sub(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b\(B|\x1b.", "", text)

    problems = []
    # **One write, and that is the point.** `drive` settles between list
    # elements, which lets the editor catch up; the whole burst and the
    # C-g go down the pty in one write so the C-g is queued behind keys
    # the editor has not read yet - which is what makes the kernel raise
    # SIGINT while `quit-flag` is the only thing that records it.
    first, second = b"\x1bOB" * 250, b"\x1bOB" * 250
    screen = plain(screen_of(drive([("nowait", first), ("sleep", 0.08),
                                    ("nowait", second), b"\x07",
                                    b"\x1b", b"x", WAIT(b"M-x")],
                                  d,
                                  settle=2.5)))
    if "[[harness: gave up" in screen:
        problems.append("after a burst of Down keys and C-g the editor did "
                        "not answer M-x - it is gone (that is "
                        "`command_loop_2`'s loop being inside the error "
                        "guard: the handler's `Quit` returned from the loop)")
    elif "M-x" not in screen:
        problems.append("M-x after the burst drew no prompt")
    return problems


def check_quit_signal():
    """C-g arrives as a signal, and is still the C-g key.

    `init_sys_modes` makes C-g the terminal's interrupt character, so the
    kernel consumes the byte and sends SIGINT; `handle_interrupt` records
    the request and the read answers `quit_char` (`read_char`,
    `keyboard.c:2806`). Both halves have to be in place, and each has been
    missing: with no SIGINT handler the signal kills the editor where it
    stands - no terminal restore, no unwind - and with no answer for the
    flag the C-g never reaches the keymaps that bind it.

    The echo area is checked here too: a `Quit` shorter than the prompt it
    replaces used to leave the prompt's tail behind it ("Quit/tmp/"),
    because the row was written without blanking the rest of it.
    """
    path = "/tmp/pty-check-quit.txt"
    open(path, "w").write("hello\n")
    problems = []

    out, exited = drive([b"\x07"], path, report_exit=True)
    if exited:
        problems.append("C-g killed the editor - the terminal's interrupt "
                        "character has no handler behind it")
    elif "Quit" not in screen_of(out):
        problems.append("C-g at top level did not report `Quit'")

    out, exited = drive([C_x + C_f, b"zzz", b"\x07"], path, report_exit=True)
    if exited:
        problems.append("C-g inside the minibuffer killed the editor")
    else:
        rows = screen_of(out).split("\n")
        last = rows[-1] if rows else ""
        if "Quit" not in last:
            problems.append("C-g inside the minibuffer did not report `Quit'")
        elif last.strip() != "Quit":
            problems.append("the echo area kept the prompt behind `Quit': "
                            "%r" % last)

    # **C-g during isearch aborts the search, not the editor.** isearch
    # reads its own keys, and a SIGINT that arrived while it was reading
    # used to leave `quit-flag` set: the read answered `quit_char` (so
    # the search aborted correctly) but nothing cleared the flag, and the
    # *next* read's `maybe-quit` raised a quit condition out of the
    # command loop's own read - which nothing caught, so the process
    # exited (measured, exit 1, with `%quit-condition` on the terminal).
    # `read_char` and `read_key_sequence` clear the flag
    # (`keyboard.c:2806`, `:11892`), and the loop's read is inside the
    # command guard now.
    path2 = "/tmp/pty-check-quit2.txt"
    open(path2, "w").write("one 8 two 88\n")
    out, exited = drive([C_x + C_f, C_a, C_k, path2.encode(), RET,
                         C_s, WAIT(b"I-search"), b"8", b"\x07", b"x"],
                        path2, report_exit=True)
    if exited:
        problems.append("C-g during isearch killed the editor")
    else:
        screen = screen_of(out)
        if "Backtrace" in screen or "%quit-condition" in screen:
            problems.append("C-g during isearch raised an uncaught quit: %r"
                            % screen.split("\n")[-3:])
        mode_lines = [r for r in screen.split("\n") if MODE_LINE_RE.search(r)]
        if not any("**" in row for row in mode_lines):
            problems.append("after C-g during isearch the editor did not "
                            "take the next key: %r" % mode_lines)
    return problems


def check_suspend():
    """C-z must hand the terminal back, stop, and take it again.

    GNU Emacs's `suspend-frame' (C-z on a terminal) does three things:
    puts the terminal back the way the shell left it, raises SIGTSTP, and
    re-enters the terminal when the job is resumed. The terminal is in
    `raw' mode here, so the kernel does not stop the process from the key
    itself - the editor has to, which is what Emacs does too.

    What this checks is the part that can be seen from outside: ncurses
    leaving the alternate screen and entering it again, with the buffer
    drawn after it. That is the failure that matters - a suspend that does
    not restore the terminal leaves the user's shell unusable, and one
    that does not re-enter it leaves the editor drawing into a screen it
    no longer owns.

    The *stop itself* cannot be seen from this harness, and that is a real
    POSIX rule rather than a gap in the test: `pty.fork' makes the child a
    session leader, its process group has no member whose parent is in the
    same session, and a stop signal sent to an orphaned process group is
    discarded. Run from a login shell in the foreground the group is not
    orphaned and the editor stops, exactly as Emacs does.
    """
    path = "/tmp/suspend.txt"
    open(path, "w").write("SUSPENDED-TEXT\n")
    out = drive([b"x", b"\x1a"], path)      # a key, then C-z
    leave = "\x1b[?1049l"                    # ncurses leaving its screen
    enter = "\x1b[?1049h"                    # and entering it again
    if leave not in out:
        return ["C-z did not hand the terminal back: ncurses never left "
                "its screen"]
    after = out[out.rindex(leave):]
    if enter not in after:
        return ["the terminal was handed back and never taken again"]
    if "SUSPENDED-TEXT" not in after[after.rindex(enter):]:
        return ["the screen was not redrawn after resuming"]
    return []


def check_buffer_menu():
    """C-x C-b shows the buffer list below, RET picks a buffer, and q leaves.

    `list-buffers' displays the list without selecting it, so the file
    keeps its window and point; `C-x o' goes to the list, and `q'
    (`quit-window') takes the list's window off the frame again. The list
    itself is the seven columns of `buff-menu.el' - the C column marking
    the buffer the list was made from, R and M for read-only and modified,
    then the name, the size, the mode and the file.

    The keys are the list's own, from its buffer-local keymap, and RET is
    the one worth driving: it arrives as the byte 13 a terminal sends, and
    it acts on the buffer on the line point is on. That makes it the check
    for two things at once - that the buffer's keymap is the one the lookup
    finds, and that the line point is on is the line the user is looking
    at. Point has to start on the first buffer's line, not on the titles',
    which is a line of the buffer's text here rather than a header line.
    """
    path = "/tmp/pty-check-menu.txt"
    other = "/tmp/pty-check-other.txt"
    open(path, "w").write("MENU-TEXT\n")
    open(other, "w").write("OTHER-TEXT\n")
    problems = []

    screen = screen_of(drive([C_x + b"\x02"], path))     # C-x C-b
    if "CRM Buffer" not in screen:
        problems.append("the list's column titles are not on the screen")
    if ".   pty-check-menu.txt" not in screen:
        # the `.` is the C column: the buffer the list was made from
        problems.append("no row for the visited file, marked `.` in the C "
                        "column")
    if "MENU-TEXT" not in screen:
        problems.append("the file's own window is gone: `list-buffers' "
                        "must not replace it")

    # C-x o into the list, then q to take its window off the frame
    screen = screen_of(drive([C_x + b"\x02", C_x + b"o", b"q"], path))
    mode_lines = [r for r in screen.split("\n") if MODE_LINE_RE.search(r)]
    if len(mode_lines) != 1:
        problems.append("after q there are %d windows, expected 1"
                        % len(mode_lines))
    if "MENU-TEXT" not in screen:
        problems.append("after q the file's text is not on the screen")

    # Visit a second file, so the list has two rows. C-x o goes into the
    # list, and RET acts on the line point starts on - the first row, the
    # buffer the list was made from, which is pty-check-other.txt. Both
    # windows then show it and the list is off the frame.
    into_list = [C_x + C_f, C_a, C_k, other.encode(), RET, C_x + b"\x02",
                 C_x + b"o"]
    screen = screen_of(drive(into_list + [RET], path))
    if "C R M Buffer" in screen:
        problems.append("RET left the list on the frame instead of showing "
                        "the buffer on the line")
    if screen.count("OTHER-TEXT") != 2:
        problems.append("RET on the first row: expected both windows to show "
                        "the buffer the list was made from, saw %d"
                        % screen.count("OTHER-TEXT"))

    # The same again with `n' first, so the line is not the one point
    # started on: down to the second row, then RET shows the other file.
    screen = screen_of(drive(into_list + [b"n", RET], path))
    if "C R M Buffer" in screen:
        problems.append("RET after n left the list on the frame")
    if "MENU-TEXT" not in screen:
        problems.append("RET after n did not show the second row's buffer")
    return problems


def check_hscroll():
    """A truncated line is reachable: the window hscrolls to keep point.

    With `truncate-lines' on, the part of a long line beyond the window
    is otherwise unreachable. Emacs's answer is `auto-hscroll-mode'
    (t by default) and `w->hscroll', which `hscroll_window_tree'
    (xdisp.c:16625) adjusts whenever point lands in the `hscroll-margin'
    (5) at either edge, putting point at the window's horizontal centre
    when `hscroll-step' is 0 - which was measured on `emacs -nw': point
    at column 239 of an 80-column window gave `window-hscroll' 199 and
    the cursor in column 40. The row drawn is `$' in its first cell (the
    left truncation glyph overwrites the character at the hscroll
    column), then the visible characters, then `$' in the last cell when
    the line runs past the view. Moving point to a short line scrolls
    back to 0, and an interactive `scroll-left' (C-x <) pins the amount
    (`window.c:7113' sets `w->min_hscroll').

    A same-size resize ends every run: an hscroll redraw is incremental,
    and this screen reader would otherwise read the new writes on top of
    the rows the old hscroll drew.
    """
    path = "/tmp/pty-check-hscroll.txt"
    with open(path, "w") as port:
        port.write("0123456789" * 25 + "\nsecond line\n")
    C_e = b"\x05"
    C_n = b"\x0e"
    M_x = b"\x1b" + b"x"
    redraw = ("resize", 24, 80)
    problems = []
    screen = screen_of(drive([M_x, b"toggle-truncate-lines", b"\r",
                              C_e, C_n, redraw], path, settle=2.5))
    rows = screen.split("\n")
    if not rows or rows[0][0] != "0":
        problems.append("with hscroll reset by the short line below, "
                        "row 0 did not begin at column 0: %r"
                        % (rows[0][:10] if rows else None))
    if len(rows) > 0 and rows[0][79:80] != "$":
        problems.append("a truncated line did not end with $: %r"
                        % (rows[0][74:80] if rows else None))
    if len(rows) < 2 or "second line" not in rows[1]:
        problems.append("the short line below was not shown after the "
                        "hscroll reset: %r" % (rows[1][:20] if len(rows) > 1
                                               else None))

    # C-e alone: point at the end of the 250-column line. Auto hscroll
    # centres it: hscroll 210, `$' overwrites character 210, characters
    # 211..249 fill columns 1..39 and the row is blank past column 40 -
    # no right `$', because the line ends inside the view.
    screen = screen_of(drive([M_x, b"toggle-truncate-lines", b"\r",
                              C_e, redraw], path, settle=2.5))
    rows = screen.split("\n")
    if not rows or rows[0][0] != "$":
        problems.append("the hscrolled row did not begin with the left "
                        "truncation glyph: %r"
                        % (rows[0][:4] if rows else None))
    if len(rows) > 0 and rows[0][1:3] != "12":
        problems.append("the row after the left glyph was not characters "
                        "211.. (got %r, wanted '12')" % rows[0][1:3])
    if len(rows) > 0 and rows[0][38:40] != "89":
        problems.append("the row's last character was not 249 (got %r, "
                        "wanted '89')" % rows[0][38:40])
    if len(rows) > 0 and rows[0][40:79] != " " * 39:
        problems.append("the hscrolled row did not run out of characters "
                        "at column 40: %r" % rows[0][40:50])

    # C-x <: scroll-left with no prefix scrolls width-2 = 78 columns and
    # pins that as the minimum; moving down to the short line then leaves
    # the window hscrolled at 78 instead of resetting it.
    screen = screen_of(drive([M_x, b"toggle-truncate-lines", b"\r",
                              b"\x18<", C_n, redraw], path, settle=2.5))
    rows = screen.split("\n")
    if not rows or rows[0][0] != "$":
        problems.append("after C-x < the row did not begin with the left "
                        "truncation glyph: %r"
                        % (rows[0][:4] if rows else None))
    if len(rows) > 0 and rows[0][1:3] != "90":
        problems.append("after C-x < the visible text did not start at "
                        "character 79 (got %r, wanted '90')"
                        % rows[0][1:3])
    if len(rows) > 0 and rows[0][79:80] != "$":
        problems.append("after C-x < the truncated line did not end with "
                        "$: %r" % rows[0][74:80])
    if len(rows) > 1 and rows[1][:2] != "$ ":
        problems.append("after C-x < the short line was not scrolled out "
                        "of view (row = %r)" % rows[1][:12])
    return problems


def check_query_replace():
    """M-% asks, and y/n/! answer it, in Emacs's words.

    `perform-replace' shows `Query replacing X with Y: (help for help)'
    per match, `y' replaces the match, `n' skips, `!' replaces the rest
    without asking, and the end says `Replaced N occurrence(s)'. The
    replacement is on screen after each key - the buffer is not saved
    here, the text check is the screen's.
    """
    path = "/tmp/pty-check-qr.txt"
    open(path, "w").write("apple apple apple\n")
    problems = []
    # M-% = ESC %; read FROM and TO, then answer y, n, y
    # The final message is the echo row's text, which partial redraws
    # may split in the byte stream (a cursor-forward between unchanged
    # glyphs); read the reconstructed screen.
    out = drive([C_x + C_f, C_a, C_k, path.encode(), RET,
                 ESC, b"%", b"apple", RET, b"pear", RET,
                 b"y", b"n", b"y"], path)
    screen = screen_of(out)
    if "Replaced 2 occurrences" not in screen:
        problems.append("y n y did not end with `Replaced 2 occurrences'")
    if "pear" not in screen:
        problems.append("the replaced text is not on the screen")
    # `!' replaces the rest without asking
    out = drive([C_x + C_f, C_a, C_k, path.encode(), RET,
                 ESC, b"%", b"apple", RET, b"pear", RET,
                 b"n", b"!"], path)
    if "Replaced 2 occurrences" not in screen_of(out):
        problems.append("`n' then `!' did not end with `Replaced 2 occurrences'")
    # q exits early with the replacements it made
    out = drive([C_x + C_f, C_a, C_k, path.encode(), RET,
                 ESC, b"%", b"apple", RET, b"pear", RET,
                 b"y", b"q"], path)
    if "Replaced 1 occurrence" not in screen_of(out):
        problems.append("`y' then `q' did not end with `Replaced 1 occurrence'")
    return problems


def check_query_replace_quit():
    """C-g during the query leaves the buffer alone and says Quit.

    The dynamic-wind cleanup clears the highlight; the command loop's
    guard reports the quit. Nothing is replaced.
    """
    path = "/tmp/pty-check-qrq.txt"
    open(path, "w").write("apple apple\n")
    problems = []
    # **The screen, not the byte stream.** With the row diff in place the
    # echo area is emitted as the cells that changed, so "Quit" need not
    # appear as a contiguous run of bytes even though it is on the screen.
    # **Each key waits for the prompt it answers.** Sent blind, a key that
    # outruns its prompt goes into the buffer or the wrong minibuffer and
    # the C-g then quits something else - the battery's between-key flake,
    # and this check has been it. The prompts are plain text on the
    # screen; measured, the query prompt's bytes carry no face run inside.
    out = screen_of(drive([C_x + C_f, C_a, C_k, path.encode(), RET,
                           ESC, b"%",
                           WAIT(b"Query replace: "), b"apple", RET,
                           WAIT(b"Query replace apple with: "), b"pear", RET,
                           WAIT(b"Query replacing apple with pear: "),
                           C_g], path))
    if "Quit" not in out:
        problems.append("C-g during query-replace did not report Quit "
                        "(screen %r)" % (out.split("\n")[-2:],))
    # no y was pressed, so nothing was replaced: no "Replaced N" message
    if "Replaced" in out:
        problems.append("C-g during query-replace ran a replacement")
    return problems


def check_query_replace_prompt():
    """M-% prompts `Query replace: ' in the prompt face, and remembers the pair.

    Three things GNU Emacs does that this did not. `format-prompt'
    closes a prompt with ": " whether or not it has a default - it
    returned the prompt untouched when it had none, so M-% prompted
    `Query replace' with the typed text hard against it. The prompt is
    drawn in the `minibuffer-prompt' face, which is what gives it its
    colour; it was drawn as one plain string with the typed text. And a
    second M-% names the last replacement pair as its default,
    `Query replace (default apple -> pear): ' - the pair, not just the
    FROM half, and with the arrow `query-replace-from-to-separator'
    spells, rather than the literal `%s' the default clause used to come
    out as.
    """
    import re as _re
    path = "/tmp/pty-check-qr-prompt.txt"
    open(path, "w").write("apple apple\n")
    problems = []

    def repaint(out):
        """The last full repaint, escapes and all."""
        return out.rsplit("\x1b[2J", 1)[-1]

    def plain(out):
        return _re.sub(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b.", "", repaint(out))

    out = drive([ESC, b"%"], path, settle=2.0)
    if "Query replace: " not in plain(out):
        problems.append("M-% did not prompt `Query replace: ' - the colon "
                        "and space a prompt is closed with are missing")

    # The prompt must carry a face of its own. The escapes are walked
    # rather than stripped so that the attributes active where the prompt
    # text came out can be read, as `isearch-scroll' does.
    sgr = set()
    prompt_marked = False
    for chunk in _re.split(r"(\x1b\[[0-9;]*[A-Za-z]|\x1b\(B|\r|\n)", repaint(out)):
        if not chunk or chunk in ("\r", "\n"):
            continue
        if chunk.startswith("\x1b["):
            mm = _re.match(r"\x1b\[([0-9;]*)([A-Za-z])", chunk)
            if mm and mm.group(2) == "m":
                sgr = set(x for x in mm.group(1).split(";") if x)
            continue
        if "Query replace" in chunk and sgr:
            prompt_marked = True
    if not prompt_marked:
        problems.append("the prompt is drawn with no face - in Emacs it "
                        "carries `minibuffer-prompt'")

    # `q' leaves the pair in the history and the buffer alone, so the
    # second M-% is the first prompt again, with a default to name.
    out = drive([ESC, b"%", b"apple", RET, b"pear", RET, b"q",
                 ESC, b"%"], path, settle=2.0)
    if "Query replace (default apple → pear): " not in plain(out):
        problems.append("a repeat M-% did not prompt with the last "
                        "replacement pair as its default")
    return problems


def check_query_replace_pair_default():
    """RET on the pair default replaces exactly as typing the two strings does.

    The FROM prompt's history holds the replacement *pairs*, spelled
    `FROM -> TO'; `query-replace--split-string' reads the chosen one back
    into its two halves. Without that the whole `apple -> pear' would
    have been taken as the FROM string, which searches for nothing.
    """
    path = "/tmp/pty-check-qr-pair.txt"
    content = "apple apple apple\n"
    problems = []
    # a first run quit before it replaces anything: the pair is recorded,
    # the buffer still reads as the file does
    first = [ESC, b"%", b"apple", RET, b"pear", RET, b"q", C_a]

    def run(label, keys):
        open(path, "w").write(content)
        return drive(keys, path, settle=2.0)

    typed = run("typed", first + [ESC, b"%", b"apple", RET, b"pear", RET, b"!"])
    if "Replaced 3 occurrences" not in screen_of(typed):
        problems.append("typing the pair replaced the wrong number of matches "
                        "(%r)" % (screen_of(typed).splitlines()[-2:],))
        return problems

    for label, keys in (("RET on the default", [ESC, b"%", RET, b"!"]),
                        ("M-p then RET", [ESC, b"%", b"\x1bp", RET, b"!"])):
        out = run(label, first + keys)
        if "Replaced 3 occurrences" not in screen_of(out):
            problems.append("%s did not replace all three matches - the pair "
                            "was not split back into FROM and TO" % label)
    return problems


def check_replace_string():
    """M-x replace-string replaces everything with no questions."""
    path = "/tmp/pty-check-rs.txt"
    open(path, "w").write("apple apple apple\n")
    problems = []
    out = drive([C_x + C_f, C_a, C_k, path.encode(), RET,
                 ESC, b"x", b"replace-string", RET,
                 b"apple", RET, b"pear", RET], path)
    if "Replaced 3 occurrences" not in out:
        problems.append("M-x replace-string did not say `Replaced 3 occurrences'")
    return problems


def check_overwrite():
    """The Insert key toggles overwrite mode, and the mode line says so.

    GNU Emacs binds `[insert]` to `overwrite-mode` (`bindings.el:1438'),
    and `minor-mode-alist`'s entry `(overwrite-mode overwrite-mode)`
    makes the mode line show that variable's value - the string
    `overwrite-mode-textual`, " Ovwrt" - inside the mode-name
    parentheses, so the mode line reads `(Fundamental Ovwrt)`.

    With it on a typed character replaces the one at point instead of
    pushing it right; the Insert key toggles it back off.
    """
    path = "/tmp/pty-check-overwrite.txt"
    open(path, "w").write("abcdef\n")
    INS = b"\x1b[2~"           # xterm's `kich1', which ncurses reads as KEY_IC
    problems = []
    # off: the character goes in and pushes the rest of the line right
    out = drive([C_x + C_f, path.encode(), RET, C_a, b"X"], path)
    screen = screen_of(out)
    if "Xabcdef" not in screen:
        problems.append("with overwrite mode off, X did not insert before "
                        "abcdef (screen %r)" % screen[:300])
    if "Ovwrt" in screen:
        problems.append("the mode line says Ovwrt with overwrite mode off "
                        "(screen %r)" % screen[:300])
    # on: X replaces the `a'
    out = drive([C_x + C_f, path.encode(), RET, C_a, INS, b"X"], path)
    screen = screen_of(out)
    if "Xbcdef" not in screen:
        problems.append("with overwrite mode on, X did not replace the `a' "
                        "(screen %r)" % screen[:300])
    if "Ovwrt" not in screen:
        problems.append("the mode line does not say Ovwrt in overwrite mode "
                        "(screen %r)" % screen[:300])
    # and the Insert key toggles it back off
    out = drive([C_x + C_f, path.encode(), RET, C_a, INS, INS, b"X"], path)
    screen = screen_of(out)
    if "Xabcdef" not in screen:
        problems.append("a second Insert did not turn overwrite mode off "
                        "(screen %r)" % screen[:300])
    return problems


def check_quoted_insert():
    """C-q reads the next key as a character.

    C-q C-g inserts a ^G without quitting; the octal digits C-q 1 0 1
    give code 65, `A'; a RET terminator is discarded; C-u 3 C-q a gives
    three of them.
    """
    path = "/tmp/pty-check-qi.txt"
    open(path, "w").write("")
    problems = []
    out = screen_of(drive([C_q, C_g], path))
    if "^G" not in out:
        problems.append("C-q C-g did not insert ^G (screen %r)" % out[-200:])
    # 101 octal is 65, `A'; the RET that terminates the digits is
    # discarded
    out = screen_of(drive([C_q, b"1", b"0", b"1", RET], path))
    if "A" not in out:
        problems.append("C-q 1 0 1 RET did not insert A")
    # a non-digit terminator is used itself as input: the code 010 = 8
    # is inserted and the `x' runs as a command
    out = screen_of(drive([C_q, b"1", b"0", b"x"], path))
    if "^Hx" not in out:
        problems.append("C-q 1 0 x did not insert ^H and run the x")
    out = screen_of(drive([C_u, b"3", C_q, b"a"], path))
    if "aaa" not in out:
        problems.append("C-u 3 C-q a did not insert aaa")
    return problems


def check_insert_file():
    """C-x i inserts a file's contents after point, mark set."""
    path = "/tmp/pty-check-ins-src.txt"
    open(path, "w").write("inserted line\n")
    problems = []
    out = drive([b"before ", C_x, b"i", C_a, C_k, path.encode(), RET],
                "/tmp/pty-check-ins.txt")
    if "before inserted line" not in out:
        problems.append("C-x i did not insert the file after `before '")
    if "Mark set" not in out:
        problems.append("C-x i did not say `Mark set' after the insert")
    return problems


def check_find_file_read_only():
    """C-x C-r visits read-only, and editing it says so."""
    path = "/tmp/pty-check-rfro.txt"
    open(path, "w").write("readonly content\n")
    problems = []
    out = drive([C_x + C_r, WAIT(b"Find file read-only: "), C_a, C_k,
                 path.encode(), RET, b"X"], path)
    if "Buffer is read-only" not in out:
        problems.append("editing a C-x C-r buffer did not say `Buffer is read-only'")
    return problems


def check_find_alternate_file():
    """C-x C-v kills the old buffer and visits the new file."""
    a = "/tmp/pty-check-faf-a.txt"
    b = "/tmp/pty-check-faf-b.txt"
    open(a, "w").write("file a\n")
    open(b, "w").write("file b\n")
    problems = []
    out = drive([C_x + C_f, WAIT(b"Find file: "), C_a, C_k, a.encode(), RET,
                 C_x, C_v, WAIT(b"Find alternate file: "),
                 C_a, C_k, b.encode(), RET], a)
    if "file b" not in out:
        problems.append("C-x C-v did not show the new file's text")
    if "pty-check-faf-b.txt" not in out:
        problems.append("C-x C-v did not visit the new file (mode line)")
    return problems


def check_revert_buffer():
    """M-x revert-buffer rereads the file, confirming edits first."""
    path = "/tmp/pty-check-rev.txt"
    open(path, "w").write("original\n")
    problems = []
    # **The answer is `yes', not `y'.** `revert-buffer' asks through
    # `yes-or-no-p' (`files.el:7280'), which is "the whole word" -
    # `y-or-n-p' is the one-key question, and this is not it. This check
    # sent `y' for a long time and passed anyway, because the whole
    # screen was repainted after every key: the *unreverted* buffer was
    # redrawn and its text contains `original' too. It only started
    # failing - correctly - when the terminal stopped repainting rows
    # that had not changed.
    out = drive([C_x + C_f, C_a, C_k, path.encode(), RET,
                 b"EDITED ", ESC, b"x", b"revert-buffer", RET,
                 b"yes", RET], path)
    if "Discard edits and reread from" not in out:
        problems.append("revert of a modified buffer did not ask "
                        "`Discard edits and reread from ...? '")
    # What the final screen holds is what says the file was reread: the
    # file's own text, and none of the edits that were thrown away.
    screen = screen_of(out)
    if "original" not in screen:
        problems.append("revert did not reread the file: the screen does "
                        "not show its text")
    if "EDITED" in screen:
        problems.append("revert did not discard the edits: the screen "
                        "still shows them")
    return problems


def check_not_modified():
    """M-~ clears the modified flag, so exit asks nothing."""
    path = "/tmp/pty-check-nm.txt"
    open(path, "w").write("hello\n")
    problems = []
    # edit, M-~, quit: no modified question, editor exits
    # `EXITED` because this check's condition *is* "the editor quit" -
    # the same race `save-y-n` had: reading the silence after the last key
    # is not the same as the editor having left.
    screen, exited = drive([b"X", M_TILDE, C_x + C_c, EXITED], path,
                           report_exit=True)
    if "Modification-flag cleared" not in screen:
        problems.append("M-~ did not say `Modification-flag cleared'")
    if not exited:
        problems.append("M-~ then C-x C-c still asked about modified buffers")
    # with a prefix it sets the flag instead
    out = drive([C_u, M_TILDE], path)
    if "Modification-flag set" not in out:
        problems.append("M-~ with a prefix did not say `Modification-flag set'")
    return problems


def check_star_interactive():
    """The `*' interactive code: `comment-indent' refuses a read-only buffer.

    `comment-indent`'s specification is `"*"` (`newcomment.el:731`), and
    `callint.c:362` peels that marker off before reading any code -
    "an error is signaled if the buffer is read-only" (`:98`). The check
    runs *before* the body, which is why the message here is the
    read-only one and not "No comment syntax defined" (a fundamental
    buffer has none); the second run pins that contrast.
    """
    path = "/tmp/pty-check-star.txt"
    open(path, "w").write("x\n")
    problems = []
    out = drive([b"\x1b", b"x", b"read-only-mode", b"\r",
                 b"\x1b", b"x", b"comment-indent", b"\r"], path,
                settle=2.0)
    if "Buffer is read-only" not in out:
        problems.append("M-x comment-indent on a read-only buffer did not "
                        "signal `Buffer is read-only'")
    out = drive([b"\x1b", b"x", b"comment-indent", b"\r"], path)
    if "No comment syntax defined" not in out:
        problems.append("M-x comment-indent on a writable buffer did not "
                        "reach its body (no `No comment syntax defined')")
    return problems


def check_find_file_substitution():
    """`//' in a name typed at `C-x C-f' goes back to the root.

    `read-file-name-default' runs the typed name through
    `substitute-in-file-name' before returning it (minibuffer.el:4192),
    and that is where a name is re-rooted: "If `//' appears, everything
    up to and including the first of those `/' is discarded"
    (fileio.c:2060). So `/tmp//tmp/x' names `/tmp/x'.

    This port left that call out entirely, so a typed `//' reached
    `expand-file-name' instead, which is the *other* rule - it collapses
    repeated slashes and keeps only a leading pair - and the name meant
    `/tmp/tmp/x'. The two functions disagree about `//' on purpose, which
    is why the substitution has to happen where Emacs puts it.
    """
    d = "/tmp/pty-check-slash"
    import os as _os
    _os.makedirs(d, exist_ok=True)
    path = _os.path.join(d, "x.txt")
    open(path, "w").write("SLASH-CONTENT\n")
    problems = []
    # `/tmp//tmp/pty-check-slash/x.txt' is `/tmp/pty-check-slash/x.txt'
    typed = "/tmp//" + d.lstrip("/") + "/x.txt"
    out = drive([C_x + C_f, C_a, C_k, typed.encode(), RET], "/tmp/pty-check-mx.txt",
                settle=2.0)
    if "SLASH-CONTENT" not in out:
        problems.append("`C-x C-f %s' did not visit %s - a `//' in a typed "
                        "name must be discarded up to, not doubled"
                        % (typed, path))
    return problems


def check_pwd():
    """M-x pwd shows the default directory; with a prefix it inserts it.

    files.el's `pwd' is a straight pair of statements -
    `(message "Directory %s" default-directory)' and `(insert
    default-directory)' - and two departures hid in it. The tree's
    `default-directory' is a zero-argument *procedure*, so the variable
    read has to be a call (without one the message reads "Directory
    #<procedure default-directory ()>"); and the C's parameter is named
    INSERT, which shadows editfns.c's `insert' procedure, so the
    inserting arm applied the prefix as a function. Both are checked
    here, and both showed only in the drawn message.
    """
    d = "/tmp/pty-check-pwd"
    import os as _os
    _os.makedirs(d, exist_ok=True)
    path = _os.path.join(d, "f.txt")
    open(path, "w").write("hello\n")
    problems = []
    out = drive([b"\x1b", b"x", b"pwd", b"\r"], path, settle=2.0)
    if "Directory " + d + "/" not in out:
        problems.append("M-x pwd did not show the default directory - it "
                        "should say `Directory %s/' for the buffer's" % d)
    if "#<procedure" in out:
        problems.append("M-x pwd printed a procedure where the directory "
                        "goes: `default-directory' is a procedure in this "
                        "tree and has to be called")
    # and with a prefix the directory goes into the buffer instead - no
    # message, so what is looked for is the text at point, with the
    # file's own first line right after it
    out = drive([C_u, b"\x1b", b"x", b"pwd", b"\r"], path, settle=2.0)
    if "Wrong type to apply" in out:
        problems.append("C-u M-x pwd applied the prefix as a function - "
                        "the parameter named `insert' shadows the "
                        "procedure")
    if d + "/hello" not in out:
        problems.append("C-u M-x pwd did not insert the default directory "
                        "at point")
    return problems


def check_set_fill_column():
    """C-u 20 C-x f sets fill-column, saying what it was."""
    path = "/tmp/pty-check-sfc.txt"
    open(path, "w").write("hello\n")
    problems = []
    out = drive([C_u, b"2", b"0", C_x, b"f"], path)
    if "Fill column set to 20 (was 70)" not in out:
        problems.append("C-u 20 C-x f did not say "
                        "`Fill column set to 20 (was 70)'")
    return problems


def check_dired():
    """C-x d opens a Dired buffer on a directory."""
    import os as _os
    d = "/tmp/pty-check-dired"
    _os.makedirs(d, exist_ok=True)
    with open(_os.path.join(d, "hello.txt"), "w") as out:
        out.write("hi\n")
    with open(_os.path.join(d, "second.txt"), "w") as out:
        out.write("ho\n")
    # a subdirectory with a file in it, for the insertion/hiding keys below
    _os.makedirs(_os.path.join(d, "subdir"), exist_ok=True)
    with open(_os.path.join(d, "subdir", "inner.txt"), "w") as out:
        out.write("in\n")
    problems = []
    import re as _re

    def plain(text):
        """TEXT with the terminal's escape sequences taken out.

        The listing carries faces now that Dired fontifies through
        font-lock - the header gets `dired-header', a name gets
        `dired-directory', a permission character gets `dired-perm-write'
        - and a terminal draws each face run with escapes around it, so
        a literal like "/tmp/x:" or "D " is not in the byte stream. The
        checks are about what is drawn, not about how, so they read the
        stripped text.
        """
        return _re.sub(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b\(B|\x1b.", "", text)

    # The prompt is waited for rather than typed at: `C-a' sent before
    # `Dired (directory): ' is up moves point in the file instead of
    # clearing the prompt's prefill.
    out = plain(drive([C_x + b"d", WAIT(b"Dired (directory)"), C_a, C_k,
                       (d + "/").encode(), RET],
                      _os.path.join(d, "hello.txt")))
    if "Dired" not in out:
        problems.append("C-x d did not enter Dired (the mode line says so)")
    if "hello.txt" not in out:
        problems.append("C-x d did not list the directory's file")
    # the header line is the directory as a directory name, which is what
    # `dired-insert-directory' takes it from
    if d + ":" not in out:
        problems.append("the listing has no header line naming the directory")

    # And the free space follows that colon, as Emacs 31 draws it: the
    # `total N' line the listing wrote is deleted and `dired--insert-disk-
    # space' puts "(SUCH available)" on the colon - as a `display' TEXT
    # PROPERTY, which the redisplay substitutes for the character it
    # stands on. Both halves are checked here because the *substitution*
    # is the part that only drawing can show: the property can be on the
    # buffer, the free space can be right, and the header still read
    # "/tmp/x:" if the renderer ignored `display'.
    if "total" in out:
        problems.append("the listing still shows the `total N' line, which "
                        "Emacs 31's `dired-free-space' deletes")
    if not _re.search(_re.escape(d) + r": \([^)]* available\)", out):
        problems.append("the header does not show the free disk space - "
                        "`dired--insert-disk-space' puts it on the colon as "
                        "a `display' property, and the redisplay must draw it")

    # And the editor started *on* a directory - `emacs /some/dir' - direds
    # it too: `find-file-noselect' sends a directory through
    # `find-directory-functions', whose value names `dired-noselect'.
    # Before that branch was ported this said
    # `; find-file: error loading <dir>'.
    out = plain(drive([], d))
    if "Dired" not in out:
        problems.append("the editor started on a directory did not enter "
                        "Dired")
    if "hello.txt" not in out:
        problems.append("the editor started on a directory did not list it")

    # And the marking keys work. `m' hands `dired-mark' the raw prefix,
    # which is nil when none was typed - and the C's body converts it with
    # `(prefix-numeric-value arg)' before the walk needs a number. Without
    # that conversion `m', `d' and `u' failed with "Wrong type argument in
    # position 2: #f", which read as "the keys do nothing".
    #
    # The editor is started *on the directory* rather than driven through
    # `C-x d', so no prompt is involved: typing into the directory prompt
    # is timing-sensitive enough that `m' and `d' sometimes landed in it.
    # The mark characters carry faces now that Dired fontifies through
    # font-lock (`dired-re-mark' gets `dired-mark-face'), so a terminal
    # draws them with escape sequences around them and the literal
    # strings "* " and "D " are not in the byte stream. Stripped before
    # the two tests, which are about the marks being made, not about how
    # they are drawn - `dired-delete' below is what exercises the drawing
    # and the deletion.
    # Read the reconstructed screen, not the raw transcript: a partial
    # redisplay of a marked line draws only the changed glyph (the `*`
    # or `D`), so the following space is not written again and the two
    # do not appear adjacent in the byte stream (the C's
    # `update_text_area` resync does the same).
    marks_out = drive([b"m", b"d"], d)
    screen = screen_of(marks_out)
    if "* " not in screen:
        problems.append("`m' in Dired did not mark the file at point")
    if "D " not in screen:
        problems.append("`d' in Dired did not flag the next file")
    out = plain(marks_out)
    if "Wrong type argument" in out:
        problems.append("a Dired marking key still fails on the prefix: "
                        "Wrong type argument in position 2: #f")
    if "read-only" in out:
        problems.append("a Dired marking key was refused as read-only")

    # And the subdirectory machinery's keys, which are bound as *symbols*
    # and reach dired-aux through the command autoload table. The listing
    # is header, `.`, `..`, hello.txt, second.txt, subdir, and
    # `dired-initial-position' leaves point on the first nontrivial file,
    # so two `n's reach the subdirectory line.
    # The insertion is a presence check on the whole transcript, but the
    # hiding is an *absence* check - and "inner.txt" was drawn when it
    # was inserted, so the transcript is the wrong place to look. The
    # newest full repaint is (`screen_of`, the reader the completion
    # checks use).
    out = plain(drive([b"n", b"n", b"i"], d))
    if "inner.txt" not in out:
        problems.append("`i' on a subdirectory did not insert its listing")
    if "/subdir:" not in out:
        problems.append("the inserted subdirectory has no header line")
    # `dired-hide-subdir' hides the body and leaves the header
    screen = screen_of(drive([b"n", b"n", b"i", b"$"], d))
    if "inner.txt" in screen:
        problems.append("`$' did not hide the subdirectory's listing")
    if "subdir:" not in screen:
        problems.append("`$' hid the subdirectory header too")
    # and pressing it again at the same header brings the body back
    screen = screen_of(drive([b"n", b"n", b"i", b"$", b"$"], d))
    if "inner.txt" not in screen:
        problems.append("a second `$' did not unhide the subdirectory")
    # The print command: `P' is a *symbol* binding like the subdirectory
    # keys, resolved through the command autoload table into dired-aux's
    # `dired-do-print'. Its prompt's INITIAL is the command line built
    # from `lpr-command' and `lpr-switches` - "lpr" with no switches -
    # and `dired-mark-prompt' names the file point is on. **WAIT reads
    # the raw stream, and a face run splits the prompt from the
    # initial input** (the prompt carries `minibuffer-prompt`, the
    # "lpr" after it the default face), so the wait is for the prompt
    # half alone; `Quit' after the C-g is what proves the prompt was
    # live. The WAIT text is inside what this check asserts, so the
    # marker check below is what keeps it from passing on its own
    # timeout.
    out = plain(drive([b"P", WAIT(b"Print hello.txt with: "), C_g], d))
    if "gave up waiting" in out:
        problems.append("`P' in Dired did not reach dired-do-print: %r"
                        % out[-300:])
    elif "Quit" not in out:
        problems.append("C-g did not leave the print prompt")

    # `w' is dired.el's own command, bound as the procedure: it copies
    # the name at point into the kill ring and echoes it. One unmarked
    # file is copied unquoted, so the echo is the name alone.
    out = plain(drive([b"w"], d))
    if "hello.txt" not in out:
        problems.append("`w' did not echo the file name it copied")

    # `Z' is `dired-do-compress', a symbol binding reachable through the
    # command autoload table. With nothing marked it asks the
    # confirmation question, whose prompt names the operation and the
    # file from point; C-g abandons it. The WAIT text is inside what
    # this check asserts, so the marker test keeps a timed-out wait
    # from passing on its own.
    # The prompt's first character can be a separate face run: when the
    # echo row previously held one glyph, `update_text_area`'s resync
    # writes the first changed glyph and then the rest, and ncurses puts
    # a face reset between them. Wait for the part after that boundary.
    out = plain(drive([b"Z", WAIT(b"or uncompress"), C_g], d))
    if "gave up waiting" in out:
        problems.append("`Z' in Dired did not reach dired-do-compress: %r"
                        % out[-300:])
    elif "Quit" not in out:
        problems.append("C-g did not leave the compress prompt")
    return problems



def check_dired_delete():
    """`d' then `x' deletes the flagged file, by key."""
    import os as _os
    d = "/tmp/pty-check-dired-delete"
    _os.makedirs(d, exist_ok=True)
    for name in ("gone.txt",):
        with open(_os.path.join(d, name), "w") as out:
            out.write("x\n")
    for name in ("keep.txt",):
        with open(_os.path.join(d, name), "w") as out:
            out.write("y\n")
    problems = []
    # Start on the directory, so no `C-x d' prompt is involved (`m' and
    # `d' have landed in that prompt before). `d' flags, `x' runs
    # `dired-do-flagged-delete', and with one file in the list the
    # confirmation is `yes-or-no-p''s - whose answer is the whole word.
    # Point starts on `gone.txt' (the listing is sorted, and `..' comes
    # before it).
    out = drive([b"d", b"x", b"yes", RET], d)
    if "read-only" in out:
        problems.append("`x' was refused as read-only - it was unbound and "
                        "self-inserted into the read-only listing")
    if "end of buffer" in out.lower():
        problems.append("`x' ran off the end of the buffer")
    if _os.path.exists(_os.path.join(d, "gone.txt")):
        problems.append("`d' then `x' did not delete the flagged file")
    if not _os.path.exists(_os.path.join(d, "keep.txt")):
        problems.append("`x' deleted a file that was not flagged")
    return problems


def check_auto_revert():
    """A file changed on disk is reverted while the editor sits idle.

    This is the end-to-end check of `autorevert.el` over the inotify
    backend: the terminal's `select` waits on the watch's descriptor
    the way Emacs's `pselect` waits on its input wait mask, the
    callback reverts the buffer, and the redisplay follows. Nothing is
    typed after startup - the change comes from another process.
    """
    import os as _os
    d = tempfile.mkdtemp(prefix="schemacs-autorevert-")
    cfg = _os.path.join(d, "config")
    _os.makedirs(_os.path.join(cfg, "schemacs"), exist_ok=True)
    open(_os.path.join(cfg, "schemacs", "init.scm"), "w").write(
        NO_SPLASH_INIT
        + "(import (schemacs files) (schemacs autorevert) (schemacs subr))\n"
        # Every file visited turns Auto-Revert Mode on, so the file on
        # the command line has it - the same hook a user would set.
        + "(add-hook *find-file-hook* (lambda () (auto-revert-mode 1)))\n")
    path = _os.path.join(d, "watched.txt")
    open(path, "w").write("before-change\n")
    problems = []

    def during():
        open(path, "w").write("changed-outside\n")
        # Give the editor time to run the callback and repaint; the
        # drain after `during' collects whatever it drew.
        time.sleep(0.8)

    out = drive([], path, during=during, config=cfg)
    screen = screen_of(out)
    if "changed-outside" not in screen:
        problems.append("the file changed on disk but the screen still "
                        "shows the old text:\n  " + repr(screen))
    if "before-change" in screen:
        problems.append("the old text is still on the screen")
    return problems


def check_scratch_eval():
    """C-j in `*scratch*' evaluates the sexp and prints the value below it.

    `lisp-interaction-mode-map` binds `C-j` to `eval-print-last-sexp`
    (`elisp-mode.el:1765`), whose body inserts the value between two
    newlines (`:1859`). The editor starts with no file, so the buffer is
    `*scratch*' in Lisp Interaction mode; the code typed is Scheme, the
    tree's evaluator. A false value prints as Emacs's `nil`.
    """
    import os as _os
    d = tempfile.mkdtemp(prefix="schemacs-scratch-")
    cfg = _os.path.join(d, "config")
    _os.makedirs(_os.path.join(cfg, "schemacs"), exist_ok=True)
    open(_os.path.join(cfg, "schemacs", "init.scm"), "w").write(
        NO_SPLASH_INIT)
    problems = []
    C_J = b"\n"          # the C-j event on a terminal is a line feed
    out = drive([b"(+ 1 2)", C_J, b"(and #f 1)", C_J], None, config=cfg)
    screen = screen_of(out)
    if "This buffer is for text that is not saved" not in screen:
        problems.append("the *scratch* buffer's initial message is not "
                        "on the screen: %r" % (screen,))
    if "(Lisp Interaction)" not in screen:
        problems.append("*scratch* is not in Lisp Interaction mode: %r"
                        % (screen,))
    if "\n3" not in screen and not re.search(r"^\(\+ 1 2\)\s*\n3\b",
                                            screen, re.M):
        problems.append("C-j did not print the value of (+ 1 2) below it: "
                        "%r" % (screen,))
    if "nil" not in screen:
        problems.append("C-j of a false value did not print nil: %r"
                        % (screen,))
    return problems


def check_winner():
    """`C-c <left>` restores the window configuration before the split.

    `winner.el` records the configuration on `post-command-hook` and
    restores it on a `winner-undo' keystroke; the mode must be on, which
    the init file here does. The check splits with `C-x 2` and presses
    the default key `C-c <left>` - two mode lines become one.
    """
    import os as _os
    d = tempfile.mkdtemp(prefix="schemacs-winner-")
    cfg = _os.path.join(d, "config")
    _os.makedirs(_os.path.join(cfg, "schemacs"), exist_ok=True)
    open(_os.path.join(cfg, "schemacs", "init.scm"), "w").write(
        NO_SPLASH_INIT)
    path = _os.path.join(d, "win.txt")
    open(path, "w").write("alpha\nbravo\ncharlie\n")
    problems = []
    M_X = b"\x1bx"
    LEFT = b"\x1bOD"      # an arrow key in application mode
    # The mode is enabled *after* the file is open, as a user would:
    # enabled from the init file it first records the scratch frame.
    out = drive([M_X + b"winner-mode", RET, C_x + b"2", C_c + LEFT],
                path, config=cfg)
    screen = screen_of(out)
    mode_lines = len(MODE_LINE_RE.findall(screen))
    if mode_lines != 1:
        problems.append(
            "after C-x 2 and C-c <left> the screen has %d mode lines, "
            "not 1 (the split was not undone):\n  %r"
            % (mode_lines, screen))
    if "alpha" not in screen:
        problems.append("the buffer text is gone after the undo: %r"
                        % (screen,))
    return problems


def check_view():
    """`v' in Dired examines the file in View mode; `q' returns to Dired.

    `dired-view-file' (`dired.el') hands the file to `view-file'
    (`view.el'), which shows it read-only with View mode on.  The mode
    line then carries the " View" lighter and `%` for the read-only
    state, which is what a terminal draws; `q' is `View-quit', which
    leaves View mode and shows the window's previous buffer - the Dired
    listing - again.  The listing and the file share one window, so the
    file's text, the mode line and the listing's header are what tell
    the two states apart.
    """
    import os as _os
    import re as _re

    def plain(text):
        return _re.sub(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b\(B|\x1b.", "", text)

    d = "/tmp/pty-check-view"
    _os.makedirs(d, exist_ok=True)
    with open(_os.path.join(d, "notes.txt"), "w") as f:
        f.write("VIEWED-CONTENT\n")
    problems = []
    # The editor starts on the directory, so point is on notes.txt
    # (`..' sorts first) and no prompt is in the way.
    out = plain(screen_of(drive([b"v", WAIT(b"VIEWED-CONTENT")], d)))
    if "VIEWED-CONTENT" not in out:
        problems.append("`v' in Dired did not show the file: %r"
                        % out.split("\n")[-4:])
    mode_line = [r for r in out.split("\n") if "notes.txt" in r]
    if not any("(Text" in r for r in mode_line):
        problems.append("the mode line does not name the major mode of the "
                        "viewed buffer: %r" % mode_line)
    if not any(" View" in r for r in mode_line):
        problems.append("the mode line does not carry View mode's lighter: "
                        "%r" % mode_line)
    if not any("%" in r for r in mode_line):
        problems.append("the mode line does not mark the viewed buffer "
                        "read-only: %r" % mode_line)
    # `q' is View-quit.  The wait is for the *Dired* mode line, because
    # the file's own name is on the screen being replaced - waiting for
    # "notes.txt" would match the view screen and prove nothing.
    out = plain(screen_of(drive([b"v", WAIT(b"VIEWED-CONTENT"), b"q",
                                 WAIT(b"Dired by name")], d)))
    if "Dired by name" not in out:
        problems.append("`q' did not return to the Dired buffer: %r"
                        % out.split("\n")[-4:])
    mode_line = [r for r in out.split("\n") if "Dired by name" in r]
    if any(" View" in r for r in mode_line):
        problems.append("`q' left View mode on: %r" % mode_line)
    return problems


def check_compile():
    """`M-x compile` runs a command, parses its errors, and `RET` visits one.

    The command is a script that prints one gcc-style line, so the
    parser's default rule table matches it.  `C-x o` selects the
    *compilation* window, `n` (`next-error-no-select`) moves point onto
    the message, and `RET` (`compile-goto-error`) visits the source at
    the line the message named.
    """
    d = tempfile.mkdtemp(prefix="pty-check-compile-")
    src = os.path.join(d, "errf.txt")
    with open(src, "w") as f:
        f.write("one\ntwo\nthree\n")
    sh = os.path.join(d, "err.sh")
    with open(sh, "w") as f:
        f.write('#!/bin/sh\necho "errf.txt:2: error: boom"\n')
    os.chmod(sh, 0o755)
    M_x = b"\x1b" + b"x"
    out = drive([M_x, b"compile", RET, WAIT(b"Compile command: "),
                 C_a, C_k, b"./err.sh", RET, WAIT(b"boom"),
                 C_x + b"o", b"n", RET],
                src)
    problems = []
    if "[[harness: gave up waiting" in out:
        problems.append("the compile prompt or its output never appeared")
    screen = screen_of(out)
    if "compilation" not in screen:
        problems.append("the compilation buffer never appeared: %r" % screen)
    if "errf.txt" not in screen:
        problems.append("RET on the message did not visit errf.txt: %r" % screen)
    if not re.search(r"\(2,|L2\b", screen):
        problems.append("the visited line was not 2: %r" % screen)
    return problems


def check_cd():
    """`M-x cd' makes the directory the buffer's `default-directory'.

    `cd' (files.el:920) resolves its argument through `locate-file' over
    `cd-path' - the CDPATH list - and hands the answer to `cd-absolute',
    which puts it in directory syntax, checks it is really a directory
    and makes it the buffer's `default-directory'. `cd' is bound to no
    key in GNU Emacs - `where-is-internal' answers nil - so M-x is the
    only way in, which is what this drives.

    The observable is the next `C-x C-f' prompt, which holds
    `default-directory'. The prompt arrives prefilled with the current
    directory, so `C-a C-k' clears it before the new path is typed.
    """
    path = "/tmp/pty-check-cd.txt"
    open(path, "w").write("hello\n")
    problems = []

    screen = screen_of(drive([b"\x1b", b"x", b"cd", b"\r",
                              C_a, C_k, b"/tmp", b"\r", C_x + C_f],
                             path, settle=2.0))
    if "Find file: " not in screen:
        problems.append("no `Find file: ' prompt after M-x cd")
    else:
        shown = screen.split("Find file: ", 1)[1].split("\n")[0].strip()
        if not shown.startswith("/tmp/"):
            problems.append("after M-x cd RET /tmp the prompt offers %r, "
                            "not something under /tmp/" % shown)

    # a directory that is not there is a message, and `default-directory'
    # is left alone - worth checking because `/etc/hostname' is a *file*,
    # on which Emacs does not say "is not a directory" either: the
    # `dir-ok' predicate rejects it in `locate-file' first.
    out = drive([b"\x1b", b"x", b"cd", b"\r", C_a, C_k,
                 b"/etc/hostname", b"\r"], path, settle=2.0)
    if "No such directory: /etc/hostname" not in out:
        problems.append("M-x cd to a file did not say "
                        "`No such directory: /etc/hostname'")

    return problems


def check_isearch_mark():
    """Leaving a search pushes the mark - and stays quiet when it should.

    `isearch-done` ends with (`isearch.el:1534`):

      (if (/= (point) isearch-opoint)
          (or (and transient-mark-mode mark-active)
              (progn (push-mark isearch-opoint t)
                     (or executing-kbd-macro (> (minibuffer-depth) 0) edit
                         (message "Mark saved where search started")))))

    Three things in this tree departed from it, all inside those five
    lines: the mark was *set* rather than **pushed**, so the mark that
    was already there never reached the mark ring; the
    `transient-mark-mode` + `mark-active` arm was missing, so a search
    that ended with the region already active moved the mark and
    announced it where Emacs leaves both alone; and the message did not
    ask whether a prompt was up.

    The second is the one a screen shows, and it is what this check is
    built on: with the region already active the message must not
    appear, and with it inactive it must. **Verified failing both ways**
    - taking the `mark-active` arm out makes the first half fail, and
    dropping the message makes the second.

    The ring half is not asserted here. It needs the back door and a
    mark-day-*already-set* state to show anything (Emacs's `push-mark`
    only reaches the ring `(when (mark t))`), and the setup that gets
    there from a keyboard is fiddly enough that the assertion was
    hollow when it was first written - it passed with the push removed.
    It is measured by hand instead; see the plan's note of 2026-10-13.
    """
    problems = []
    path = "/tmp/pty-check-isearch-mark.txt"
    open(path, "w").write("alpha beta gamma\n")

    # The region is not active, so `isearch-done` pushes the search's
    # start onto the mark ring and says so.
    screen = drive([C_s, b"beta", RET], path)
    if "Mark saved where search started" not in screen:
        problems.append("`C-s beta RET` did not say `Mark saved where "
                        "search started`")

    # `C-@` is `set-mark-command` - "Mark set" - and `C-f` moves point,
    # which leaves the region *active*. Emacs's `(or (and
    # transient-mark-mode mark-active) ...)` short-circuits on that arm
    # and says nothing at all. **`C-f` and not `C-e`**: from the end of
    # the line the forward search finds nothing (`Failing I-search`), and
    # a failed search leaves point where it started - so `(point)` *is*
    # `isearch-opoint` and the block is skipped for a reason that has
    # nothing to do with the mark. Measured: that version of this check
    # passed with the arm removed, which is how it was found.
    screen2 = drive([b"\x00", C_f, C_s, b"beta", RET], path)
    if "Mark saved where search started" in screen2:
        problems.append("the mark was moved and announced with the region "
                        "already active - Emacs's `(and transient-mark-mode "
                        "mark-active)` arm is taken and it says nothing")
    return problems


def check_comment_commands():
    """The comment commands - `newcomment.el`'s, on a `.scm' file.

    `M-;` is `comment-dwim` (`bindings.el:1603`), `C-x ;` is
    `comment-set-column` and `C-x C-;` is `comment-line`; a terminal
    cannot tell `C-;` from `ESC` (`(event-convert-list '(control ?;))` is
    27), so `comment-line` is driven through M-x here, which is Emacs's
    own road to it. `comment-dwim`'s blank-line branch is the one arm a
    key reaches on a terminal.

    The expectations are Emacs 31.1's on the same `.scm' buffer:
    `(comment-line 1)` on "hello" gives ";; hello" (scheme-mode's
    `comment-add` is 1), and a second call on the commented line takes it
    back.
    """
    problems = []
    C_p = b"\x10"   # C-p, previous-line
    path = "/tmp/pty-check-comment.scm"
    open(path, "w").write("hello\nworld\n")

    def rows(screen):
        return [r.rstrip() for r in screen.split("\n")[:4]]

    # M-x comment-line: line 1 becomes ";; hello".
    screen = screen_of(drive([b"\x1bx", b"comment-line", b"\r"], path))
    got = rows(screen)
    if ";; hello" not in got[0]:
        problems.append("comment-line did not comment the line: %r" % (got,))

    # ...and again on the same line takes it back: C-p puts point back on
    # the commented line, and comment-or-uncomment-region sees a comment.
    screen = screen_of(drive([b"\x1bx", b"comment-line", b"\r",
                              C_p,
                              b"\x1bx", b"comment-line", b"\r"], path))
    got = rows(screen)
    if "hello" not in got[0] or ";;" in got[0]:
        problems.append("comment-line did not uncomment the line: %r" % (got,))

    # M-; on a blank line inserts an empty comment (`comment-add` 1 makes
    # it ";; ").
    blank = "/tmp/pty-check-comment-blank.scm"
    open(blank, "w").write("\n")
    screen = screen_of(drive([b"\x1b;"], blank))
    got = rows(screen)
    if ";;" not in got[0]:
        problems.append("M-; on a blank line inserted no comment: %r" % (got,))

    return problems


def check_tab_line():
    """The tab line, on a terminal.

    `global-tab-line-mode` turns `tab-line-mode` on in every buffer, and
    the redisplay draws a row above each window's text -
    `window_wants_tab_line` (`window.c:6101`) and
    `render-window-tab-line!`. This is the one check that runs with the
    mode on (`TAB_LINE_CONFIG_HOME`); every other check has it off, so
    their text rows start at the frame's top.

    Three things: the row sits directly above the window's text (below
    the menu bar, which a terminal frame draws on row 0) and names the
    buffer the window shows; switching buffer *adds* a tab rather than
    replacing the row; and a tab line whose tabs fit shows **no scroll
    arrows** - `tab-line-auto-hscroll` decides that with
    `(vertical-motion 1)` in a scratch buffer, so an arrow here means
    `vertical-motion` measured the wrong buffer.
    """
    problems = []

    def tab_row(rows):
        # The tab line is the row among the top few that carries the
        # buffer's name and the `|` separators a terminal uses.
        for i, row in enumerate(rows[:3]):
            if "pty-check-tab.txt" in row and "|" in row:
                return i, row
        return None, None

    path = "/tmp/pty-check-tab.txt"
    open(path, "w").write("the file\n")
    rows = screen_of(drive([], path, config=TAB_LINE_CONFIG_HOME)).split("\n")
    at, row = tab_row(rows)
    if at is None:
        problems.append("no tab line above the text: %r" % (rows[:3],))
    else:
        if "the file" not in rows[at + 1]:
            problems.append("the tab line is not directly above the text: %r"
                            % (rows[at:at + 2],))
        if "|>" in row or "> |" in row:
            problems.append("a tab line whose tabs fit shows a scroll arrow: "
                            "%r" % (row,))

    screen = screen_of(drive([b"\x18b", b"*scratch*\r"], path,
                             config=TAB_LINE_CONFIG_HOME))
    rows = screen.split("\n")
    at, row = tab_row(rows)
    if at is None or "*scratch*" not in row:
        problems.append("the new buffer's tab is not in the tab line: %r"
                        % (rows[:3],))
    elif "pty-check-tab.txt" not in row:
        problems.append("the old tab went away instead of staying: %r" % (row,))

    # **Away and back must draw the row again.** `C-x <left>`/`C-x <right>`
    # switch the window's buffer; the tab line's *characters* are the same
    # before and after (the same tabs in the same order) while the current
    # tab's *face* moves - so a skip that compares with `equal?` left the
    # wiped row blank, and the only thing left on screen was the tab bar's
    # one tab, which looked like a tab line showing one tab.
    left, right = b"\x18\x1bOD", b"\x18\x1bOC"
    rows = screen_of(drive([left, right], path,
                           config=TAB_LINE_CONFIG_HOME)).split("\n")
    at, row = tab_row(rows)
    if at is None:
        problems.append("the tab line disappeared after C-x <left> C-x <right>:"
                        " %r" % (rows[:3],))
    elif "pty-check-tab.txt" not in row or "*scratch*" not in row:
        problems.append("the tab line lost its tabs after a round trip: %r"
                        % (row,))
    return problems


def check_tab_bar():
    """The tab bar, on a terminal - `tab-bar.el`.

    `tab-bar-mode` puts `tab-bar-lines` on every frame, which reserves a
    row above the text (`FRAME_TAB_BAR_LINES`); `update-tab-bar` builds
    the items from `tab-bar-format` and `display-tab-bar` draws them
    under the menu bar. This check runs with the mode on only
    (`TAB_BAR_CONFIG_HOME`).

    Two things: the bar names the frame's one tab and sits directly
    above the text, and `C-x t 2` adds a tab rather than replacing the
    row - the new tab's name follows the buffer it was made on, and the
    old tab keeps the name it had.
    """
    problems = []

    def bar_row(rows):
        for i, row in enumerate(rows[:3]):
            if "pty-check-bar.txt" in row and "|" in row:
                return i, row
        return None, None

    path = "/tmp/pty-check-bar.txt"
    open(path, "w").write("the file\n")
    rows = screen_of(drive([], path, config=TAB_BAR_CONFIG_HOME)).split("\n")
    at, row = bar_row(rows)
    if at is None:
        problems.append("no tab bar above the text: %r" % (rows[:3],))
    else:
        if "the file" not in rows[at + 1]:
            problems.append("the tab bar is not directly above the text: %r"
                            % (rows[at:at + 2],))
        if "+" not in row:
            problems.append("the tab bar has no \"+\" button: %r" % (row,))
        if not row.rstrip().endswith("CLOCK"):
            problems.append("the right-aligned item is not at the right edge: "
                            "%r" % (row,))

    # C-x t 2 makes a second tab; C-x b *scratch* renames the current one.
    screen = screen_of(drive([b"\x18t2", b"\x18b", b"*scratch*\r", b"C-x"],
                             path, config=TAB_BAR_CONFIG_HOME))
    rows = screen.split("\n")
    at, row = bar_row(rows)
    if at is None:
        problems.append("the tab bar went away after adding a tab: %r"
                        % (rows[:3],))
    elif "*scratch*" not in row:
        problems.append("the new tab is not in the tab bar: %r" % (row,))
    elif "pty-check-bar.txt" not in row:
        problems.append("the old tab went away instead of staying: %r" % (row,))
    return problems


def check_no_display():
    """`se -w' with no display says so and exits 1, instead of crashing.

    Gtk needs a display.  The front end threw the answer of `init-check!'
    away and went on to make a `GtkWindow' with no screen behind it: Gtk
    logged three `GTK_IS_STYLE_PROVIDER_PRIVATE' assertions, dereferenced
    the NULL it had been handed, and the process died with a
    segmentation fault - exit status -11, which is what this check saw
    before the fix.  Emacs dies in the same place (`gtk_init',
    `pgtkterm.c:7133'), but says what is wrong first.

    An `ssh' login has no display unless X is forwarded, and that is how
    this was found.
    """
    env = dict(os.environ)
    for var in ("DISPLAY", "WAYLAND_DISPLAY", "GDK_BACKEND"):
        env.pop(var, None)
    env["XDG_CONFIG_HOME"] = TEST_CONFIG_HOME
    p = subprocess.run([os.path.join(REPO, "bin", "se"), "-w"],
                       capture_output=True, text=True, cwd=REPO,
                       env=env, timeout=180)
    out = (p.stdout or "") + (p.stderr or "")
    problems = []
    if p.returncode == -signal.SIGSEGV:
        problems.append("the editor segfaulted instead of reporting the display")
    elif p.returncode != 1:
        problems.append("exit status %d, expected 1" % p.returncode)
    if "cannot open a display" not in out:
        problems.append("no message about the display: %r" % out[-300:])
    return problems


def check_tty_menu():
    """The terminal's menu bar and its drop-down menus.

    A terminal frame draws a menu bar as its first row - `display_menu_bar`
    (`xdisp.c:27756`) - and F10 drops the menu-bar item down
    (`menu-bar-open`, `menu-bar.el:2829`) as a deck of panes drawn by
    `tty_menu_show` (`term.c:4023`). This is the one check that runs with
    the bar *on* (`MENUBAR_CONFIG_HOME`); every other check has it off so
    that its text rows start at the frame's top.

    Four things are asserted, and the third is the one that cost a bug:
    the bar is the first row; left and right move between menus (the
    arrows are `right-char`/`left-char`, which
    `tty-menu-navigation-map` substitutes); C-g pops a menu-bar menu
    down *without* "Quit", because a menu-bar position is a
    `MENU_FOR_CLICK` and `tty_menu_activate` only signals for a menu that
    was not clicked open; and the arrows wrap - down past the last entry
    returns to the top, up past the first goes to the bottom. That last
    one was a missing `leave = 0`, which made a scroll *end* the menu
    and run whatever item the cursor was on.
    """
    problems = []

    rows = screen_of(drive([], None, config=MENUBAR_CONFIG_HOME)).split("\n")
    if not rows or not rows[0].startswith("File"):
        problems.append("the menu bar is not the frame's first row: %r"
                        % (rows[:2],))

    screen = screen_of(drive([b"\x1b[21~"], None,
                             config=MENUBAR_CONFIG_HOME))
    if "Visit New File" not in screen:
        problems.append("F10 did not drop the File menu down: %r"
                        % screen.split("\n")[-3:])

    # ...and each item carries the keys that run it, which is
    # `parse_menu_item`'s ITEM_PROPERTY_KEYEQ: `where-is-internal` over
    # the active maps, `key-description`'d, and right-aligned by
    # `tty_menu_show` after the item's name. The bar itself has no key
    # equivalents - the C returns before computing them for `inmenubar >
    # 0` - so this is the drop-down's own.
    for label, keys in ((b"Visit New File...", b"C-x C-f"),
                        (b"Save As...", b"C-x C-w"),
                        (b"Remove Other Windows", b"C-x 1")):
        row = [r for r in screen.split("\n") if label.decode() in r]
        if not row or keys.decode() not in row[0]:
            problems.append("the File menu's %r carries no %r: %r"
                            % (label.decode(), keys.decode(),
                               row[0].strip() if row else None))

    screen = screen_of(drive([b"\x1b[21~", b"\x1bOC"], None,
                             config=MENUBAR_CONFIG_HOME))
    if "Visit New File" in screen:
        problems.append("the right arrow did not leave the File menu")
    if "Select All" not in screen and "Paste" not in screen:
        problems.append("the right arrow did not move to the Edit menu: %r"
                        % screen.split("\n")[-3:])

    screen = screen_of(drive([b"\x1b[21~", b"\x07"], None,
                             config=MENUBAR_CONFIG_HOME))
    if "Visit New File" in screen:
        problems.append("C-g did not pop the menu down")
    if "Quit" in screen.split("\n")[-1]:
        problems.append("cancelling a menu-bar menu said Quit, which "
                        "`MENU_FOR_CLICK` exists to prevent")

    # Arrowing past the end wraps to the top - `tty_menu_activate`'s
    # MI_SCROLL_FORWARD case sets `y = min_y` and `first_item = 0`
    # (`term.c:3751`), and ends with `leave = 0` because scrolling is
    # navigation and not a choice. Without that line the loop *ended*
    # with RESULT, PANE and SELIDX still holding the item under the
    # cursor, so a down arrow at the bottom ran the last item - which on
    # the File menu is Quit, so the editor exited as well.
    #
    # The File menu is 25 entries, so 24 downs sit on the last and the
    # 25th wraps to "Visit New File...". RET then prompts. (The menu grew
    # with Print, New Tab, Close Tab and the two project entries after
    # this check was first calibrated; the count is the menu's, like the
    # Options one above.)
    screen = screen_of(drive([b"\x1b[21~"] + [b"\x1bOB"] * 25 + [b"\r"],
                             None, config=MENUBAR_CONFIG_HOME))
    if "Find file: " not in screen:
        problems.append("25 down arrows did not wrap back to the top of "
                        "the File menu: %r" % (screen.split("\n")[-3:],))

    # ...and the other way: one up from the top wraps to the bottom
    # item, which on the File menu is Quit, so the editor leaves.
    # `EXITED` rather than reading the silence after RET: the editor
    # writes its screen and *then* goes, and a check that kills it in
    # between reads as "still running" - the race `save-y-n` had.
    _, exited = drive([b"\x1b[21~", b"\x1bOA", b"\r", EXITED], None,
                      config=MENUBAR_CONFIG_HOME, report_exit=True)
    if not exited:
        problems.append("one up arrow did not wrap to the bottom of the "
                        "File menu (the Quit item)")

    return problems



def check_fill_paragraph():
    """M-q fills the paragraph at point, and the saved file is Emacs's.

    The input and the expected output are the ones `fill-tests.scm` uses:
    a long line wrapped at the default `fill-column` of 70, with Emacs
    31.1's own answer compared byte for byte. Filling is only visible on
    the screen as a *wrap* ("characters in total." moves off the truncated
    first line onto a second one), so the check saves and reads the file.
    """
    path = "/tmp/pty-check-fill.txt"
    open(path, "w").write(
        "This is a long line of text that should be wrapped at the fill "
        "column of this buffer because it is longer than seventy "
        "characters in total.\n")
    # Emacs 31.1's own answer for this input at `fill-column' 70.
    expect = ("This is a long line of text that should be wrapped at the "
              "fill column\nof this buffer because it is longer than "
              "seventy characters in total.\n")
    problems = []
    out = drive([C_x + C_f, C_a, C_k, path.encode(), RET,
                 ESC, b"q", C_x + C_s], path)
    got = open(path).read()
    if got != expect:
        problems.append("after M-q the file is not Emacs's fill: %r" % (got,))
    if "modified" in out and "Wrote" not in out and "wrote" not in out:
        problems.append("C-x C-s did not report the save")
    return problems


def check_comment_continuation():
    """ESC j continues a Lisp comment, and the saved file is Emacs's.

    `M-j` is `default-indent-new-line` (`bindings.el:1604`), which is
    `comment-line-break-function`'s caller, so this drives the whole
    chain: `insert-newline`, `comment-beginning`, the adaptive prefix,
    `comment-indent-new-line` and the `;;` it repeats. Emacs 31.1 with
    `M-j` at the end of the comment line writes exactly these bytes.
    """
    path = "/tmp/pty-check-comment.scm"
    open(path, "w").write(";; aaa bbb\n")
    expect = ";; aaa bbb\n;; \n"
    problems = []
    out = drive([C_x + C_f, C_a, C_k, path.encode(), RET,
                 C_e, ESC, b"j", C_x + C_s], path)
    got = open(path).read()
    if got != expect:
        problems.append("after M-j the file is not Emacs's continuation: %r"
                        % (got,))
    if "modified" in out and "Wrote" not in out and "wrote" not in out:
        problems.append("C-x C-s did not report the save")
    return problems


def check_narrow():
    """C-x n n narrows to the region, show it, and C-x n w widens again.

    `narrow-to-region` is a command in `editfns.c` (interactive spec
    "r"), and `narrow-map` (`bindings.el:1214`) is what `C-x n` reaches.
    Until 2026-11-17 neither the specs nor the bindings existed, so
    `C-x n n` was an undefined key and did nothing; this drives the whole
    path - `C-SPC` for the mark, the motion, the key, the disabled
    command's prompt, the redisplay and the widened screen.
    """
    path = "/tmp/pty-check-narrow.txt"
    open(path, "w").write("alpha\nbravo\ncharlie\ndelta\n")
    problems = []
    C_SPC = b"\x00"   # C-SPC, `set-mark-command`
    C_N = b"\x0e"     # C-n, `next-line`
    # C-SPC activates the mark at point 1; C-n C-n puts point on "charlie"
    # (line 3), so the region is [1, line-3 start) and narrowing hides
    # "alpha" and "bravo".
    out = drive([C_x + C_f, C_a, C_k, path.encode(), RET,
                 C_SPC, C_N, C_N, C_x + b"nn",
                 # `narrow-to-region` is disabled by default
                 # (`bindings.el:1111`), so Emacs asks first; SPC is
                 # "only this once".
                 WAIT(b"Use this command?"), b" "],
                path)
    # The region is [1, the start of line 3), so after narrowing "alpha"
    # and "bravo" are shown and "charlie" is not.
    screen = screen_of(out)
    if "alpha" not in screen:
        problems.append("after C-x n n the first line of the region is "
                        "gone: no alpha on the screen")
    if "bravo" not in screen:
        problems.append("after C-x n n the second line of the region is "
                        "gone")
    if "charlie" in screen:
        problems.append("after C-x n n a line outside the region is still "
                        "drawn")
    # And back out - **after typing a character**, which is where the
    # line-break cache used to come apart. The cache is a fact about the
    # *text* and must be told the text's `BEG`/`Z`; told `BEGV`/`ZV`
    # instead, an insertion while narrowed shifted its basis, and after
    # `C-x n w` the rest of the file was drawn as one line with "^J"
    # where its newlines were.
    out = drive([C_x + C_f, C_a, C_k, path.encode(), RET,
                 C_SPC, C_N, C_N, C_x + b"nn",
                 WAIT(b"Use this command?"), b" ",
                 b"x",
                 C_x + b"nw"],
                path)
    screen = screen_of(out)
    if "charlie" not in screen:
        problems.append("after C-x n w the hidden line is not back")
    if "^J" in screen:
        problems.append("after widening, newlines are drawn as ^J: the "
                        "line-break cache has a stale basis")
    rows = [r.rstrip() for r in screen.split("\n")]
    if not any("delta" in r and "charlie" not in r for r in rows):
        problems.append("after widening, the last line is not on a row of "
                        "its own: %r" % (rows[:6],))
    return problems


def check_smerge():
    """M-x smerge-mode on a conflict, then C-c ^ u keeps the upper chunk.

    `smerge-mode` is a minor mode over `smerge-mode-map` (the C-c ^
    prefix), and `smerge-keep-upper` is `C-c ^ u`. This drives the
    mode through its command, the prefix lookup, the keep command and
    the redisplay; the conflict markers and the lower chunk must be
    gone and the upper chunk left.
    """
    path = "/tmp/pty-check-smerge.txt"
    open(path, "w").write(
        "<<<<<<< HEAD\nupper\n=======\nlower\n>>>>>>> other\n")
    problems = []
    out = drive([C_x + C_f, C_a, C_k, path.encode(), RET,
                 ESC, b"x", b"smerge-mode", RET,
                 WAIT(b"SMerge"),
                 C_c + b"^", b"u"],
                path)
    screen = screen_of(out)
    if "upper" not in screen:
        problems.append("after C-c ^ u the upper chunk is not on the screen")
    if "lower" in screen:
        problems.append("after C-c ^ u the lower chunk is still drawn")
    if "<<<<<<<" in screen:
        problems.append("after C-c ^ u the conflict markers are still "
                        "drawn")
    return problems


def check_magit():
    """C-x g opens Magit's status buffer with no init file importing Magit.

    The global binding is `(schemacs external magit magit-autoloads)`'s -
    Emacs's generated `magit-autoloads.el`'s form, loaded by
    `schemacs/main.scm` before the editor starts - and the command it
    names is resolved through `%command-autoloads` on the first press,
    so none of Magit's 47 libraries is loaded until then. The repository
    is this tree, which `drive` makes the default directory.
    """
    problems = []
    out = drive([C_x + b"g", WAIT(b"Head:")], None, settle=6.0)
    screen = screen_of(out)
    if "harness: gave up waiting" in screen:
        problems.append("C-x g never drew the Magit status buffer")
    if "Head:" not in screen:
        problems.append("the status buffer's Head: header is not drawn")
    if "magit: " not in screen:
        problems.append("the mode line does not name the status buffer")
    for bad in ("Wrong type", "Unbound variable", "slot-missing",
                "magit-process is not ported"):
        if bad in screen:
            problems.append("Magit status failed with %r on the screen"
                            % (bad,))
    # The Jump transient and one of its section jumpers. Its suffixes are
    # `magit-define-section-jumper's, so the menu must show Emacs's
    # descriptions (`(BUG: no description)' is the missing prototype) and
    # choosing one must close the menu and put point on the section. The
    # bugs this walks over - the prefix setter, the overriding keymap
    # read, the minor-mode list, the nil remember-value - each left an
    # error on this screen.
    out = drive([C_x + b"g", WAIT(b"Head:"), b"j", WAIT(b"Jump to"),
                 b"n", ("sleep", 0.6)], None, settle=6.0)
    screen = screen_of(out)
    if "harness: gave up waiting" in screen:
        problems.append("the Jump transient never drew")
    if "BUG: no description" in screen:
        problems.append("the Jump menu lost its suffix descriptions")
    if "Jump to" in screen and "Untracked files" not in screen:
        problems.append("choosing a jumper did not leave the transient")
    if "Wrong type" in screen or "No way to read" in screen \
            or "Unbound variable" in screen:
        problems.append("choosing a jumper raised: %r"
                        % (screen[-200:],))
    # "c" opens the commit transient (`magit-mode-map`'s "c" ->
    # `magit-commit', a `transient-define-prefix').  Its body answers
    # `magit-commit-message-buffer' first and calls `transient-setup'
    # only when that is nil; the port read `(git-commit-mode)` - the
    # *command* of that name - where Emacs reads the minor-mode
    # *variable*, so every buffer in the repository matched, the command
    # answered the status buffer itself and no menu appeared: "c in
    # Magit does nothing".
    # (No C-g afterwards: `screen_of` is the newest full repaint, and
    # quitting the transient repaints the status buffer over it.)
    out = drive([C_x + b"g", WAIT(b"Head:"), b"c", WAIT(b"Arguments"),
                 ("sleep", 0.5)], None, settle=6.0)
    screen = screen_of(out)
    if "harness: gave up waiting" in screen:
        problems.append("the commit transient never drew")
    if "Create" not in screen or "Commit" not in screen:
        problems.append("c did not open the commit menu (screen %r)"
                        % (screen[-300:],))
    for bad in ("Wrong type", "Unbound variable", "No way to read"):
        if bad in screen:
            problems.append("c in Magit raised %r" % (bad,))
    # RET on a section heading opens its buffer in another window rather
    # than replacing what a window already shows: that is
    # `display-buffer-fallback-action' (`window.el:8138') - the split
    # (`display-buffer--maybe-pop-up-frame-or-window') comes *before*
    # `display-buffer-use-some-window', and Magit's traditional display
    # function passes a nil action for a diff/revision/stash/status
    # buffer. The heading is found through the back door because it sits
    # after the diff text the status buffer carries; the RET itself is
    # the front end's own event (`dispatch-input-event'), not a call to
    # the command.
    instance = "pty-magit-ret"
    answer = {}
    saved = {k: os.environ.get(k)
             for k in ("SCHEMACS_REPL", "SCHEMACS_INSTANCE",
                       "XDG_RUNTIME_DIR")}
    os.environ["SCHEMACS_REPL"] = "1"
    os.environ["SCHEMACS_INSTANCE"] = instance
    os.environ["XDG_RUNTIME_DIR"] = tempfile.mkdtemp(prefix="magit-ret-")

    def client(expr, timeout=120):
        # The door serves one session at a time; a client that loses the
        # race with the previous one's disconnect gets no greeting and
        # waits for ever (`repl` has no timeout of its own).
        for attempt in range(3):
            try:
                res = subprocess.run(["repl", "-e", expr, instance],
                                     capture_output=True, text=True,
                                     cwd=REPO, timeout=timeout)
            except subprocess.TimeoutExpired:
                continue
            if "nothing is answering" not in (res.stderr or ""):
                return res
            time.sleep(0.5)
        return None

    def press_ret_on_stashes():
        # ONE session for both steps: the door serves one at a time, and
        # two clients back to back race the previous session's teardown.
        found = client(
            '(with-current-buffer (get-buffer "magit: schemacs")'
            ' (goto-char (point-min))'
            ' (if (re-search-forward "^Stashes" #f #t)'
            '     (begin (beginning-of-line)'
            '            (set-window-point (selected-window) (point))'
            '            (dispatch-input-event (*current-frame*) 13)'
            '            "found")'
            '     "missing"))')
        answer["stashes"] = (found.stdout.strip() if found else "")
        time.sleep(0.5)

    try:
        out = drive([C_x + b"g", WAIT(b"Head:"), ("sleep", 1.0)], None,
                    settle=6.0, during=press_ret_on_stashes)
    finally:
        for k, v in saved.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
    screen = screen_of(out)
    if "harness: gave up waiting" in screen:
        problems.append("the status buffer never drew before RET on Stashes")
    elif "found" not in answer.get("stashes", ""):
        problems.append("the status buffer has no Stashes heading to press "
                        "RET on (%r)" % (answer.get("stashes"),))
    if "magit-stashes: schemacs" not in screen:
        problems.append(
            "RET on the Stashes heading did not open magit-stashes in a "
            "window (screen %r)" % (screen[-300:],))
    return problems


def check_wildcards():
    """`C-x C-f` on a wildcard visits every match - `find-file`'s list arm.

    `find-file` expands the pattern (`files.el:2055`) and calls
    `pop-to-buffer-same-window` over the buffers *reversed*, so the first
    match alphabetically is left selected.  A flag that is not expanded
    visits a literal buffer named `wl-*.txt`, which the mode line would
    show - so the check reads the mode line *and* the file's text, then
    asks the Buffer Menu for both names.
    """
    d = tempfile.mkdtemp(prefix="pty-check-wildcards-")
    for name in ("wl-a.txt", "wl-b.txt"):
        with open(os.path.join(d, name), "w") as f:
            f.write("wild %s\n" % name)
    path = os.path.join(d, "wl-a.txt")
    out = drive([C_x + C_f, WAIT(b"Find file: "), C_a, C_k,
                 os.path.join(d, "wl-*.txt").encode(), RET],
                path)
    problems = []
    if "[[harness: gave up waiting" in out:
        problems.append("the Find file: prompt never appeared")
    screen = screen_of(out)
    if "wild wl-a.txt" not in screen:
        problems.append("the first match's text is not on screen: %r" % screen)
    if "wl-a.txt" not in screen:
        problems.append("the first match is not the selected buffer: %r" % screen)
    # Both files were visited: the Buffer Menu lists them both. (A
    # second editor, because one `drive`'s `screen_of` is its last
    # screen, and the first assertion above needs the file's own text.)
    out2 = drive([C_x + C_f, WAIT(b"Find file: "), C_a, C_k,
                  os.path.join(d, "wl-*.txt").encode(), RET,
                  C_x + b"\x02"],
                 path, settle=0.6)
    screen2 = screen_of(out2)
    for name in ("wl-a.txt", "wl-b.txt"):
        if name not in screen2:
            problems.append("the buffer list does not hold %s: %r" % (name, screen2))
    return problems


def check_eshell_redraw():
    """Running a command in Eshell does not clear and repaint the frame.

    Eshell's argument parser wraps every command in a `save-restriction'
    around `narrow-to-region'. That sets the buffer's `clip_changed'
    (`buffer.h:705`); it is not a request to clear the frame.
    `reconsider_clip_changes` (`xdisp.c:17293`) sees the bounds are back
    to what the window's matrix was built from, and the redisplay has
    nothing to redraw. Setting the global `windows-or-buffers-changed`
    there cleared the surface and rebuilt every window's matrix on every
    command.
    """
    import tempfile
    home = tempfile.mkdtemp(prefix="pty-eshell-")
    os.makedirs(os.path.join(home, "schemacs"))
    open(os.path.join(home, "schemacs", "init.scm"), "w").write(
        '(import (schemacs startup))\n'
        '(inhibit-startup-screen #t)\n')
    M_x = b"\x1bx"
    # A throwaway start warms the auto-compile cache: a compile note
    # arriving inside the measured segments would look like redraw output.
    drive([], None, settle=1.0, config=home)
    segs = []
    out = drive([M_x, b"eshell", RET, WAIT(b"$ "),
                 b"ls", RET, WAIT(b"Makefile")],
                None, settle=2.5, segments=segs, config=home)
    problems = []
    if len(segs) < 5:
        return ["the harness recorded %d key segments, not 5" % len(segs)]
    typed, ran = segs[-2][1], segs[-1][1]
    clears = ("\x1b[2J", "\x1b[H\x1b[2J")
    for what, text in (("typing ls", typed), ("the command's output", ran)):
        if any(c in text for c in clears):
            problems.append("%s cleared the whole screen: %r"
                            % (what, text[:200]))
    screen = screen_of(out)
    if "Makefile" not in screen:
        problems.append("the ls command's output is not on the screen: %r"
                        % screen)
    if "illegal" in out.lower() or "unbound variable" in out.lower():
        problems.append("Eshell reported an error: %r" % out[-500:])
    return problems


def check_eshell_grep():
    """Eshell's `grep foo file' opens the output in a real *grep* buffer.

    `eshell-grep' passes `grep-mode' to `eshell-compile', as Emacs does;
    when grep mode was unported the seam was nil, so `compilation-start'
    defaulted to `compilation-mode' and the buffer was named
    *compilation*.  The buffer name and mode now match Emacs.
    """
    import tempfile
    root = tempfile.mkdtemp(prefix="pty-grep-")
    path = os.path.join(root, "a.txt")
    open(path, "w").write("foo\nbar\n")
    home = tempfile.mkdtemp(prefix="pty-grep-config-")
    os.makedirs(os.path.join(home, "schemacs"))
    open(os.path.join(home, "schemacs", "init.scm"), "w").write(
        '(import (schemacs startup))\n'
        '(import (schemacs frame))\n'
        '(inhibit-startup-screen #t)\n'
        "(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))\n")
    M_x = b"\x1bx"
    drive([], None, settle=1.0, config=home)
    out = drive([M_x, b"eshell", RET, WAIT(b"$ "),
                 ("grep foo " + path).encode(), RET,
                 WAIT(b"Grep finished")],
                None, settle=2.5, config=home)
    problems = []
    screen = screen_of(out)
    if "*grep*" not in screen:
        problems.append("the results buffer is not named *grep*: %r" % screen)
    if "Grep" not in screen:
        problems.append("the results buffer is not in Grep mode: %r" % screen)
    if "a.txt:1:foo" not in out:
        problems.append("the grep hit is not shown: %r" % out[-500:])
    if "illegal" in out.lower() or "unbound variable" in out.lower():
        problems.append("Eshell reported an error: %r" % out[-500:])
    return problems


def check_eshell_completion():
    """TAB completing a file argument after earlier Eshell args works.

    `pcomplete--here` pushed each already-typed argument onto
    `pcomplete-seen` with `(cons X #f)` - a dotted pair here - and
    `pcomplete-completions-at-point` then mapped over it ("Not a list").
    `grep foo AG<TAB>` is the reported case: `foo` is recorded as the
    previous argument and `AG` completes to `AGENTS.md`.
    """
    M_x = b"\x1bx"
    home = tempfile.mkdtemp(prefix="pty-eshell-cmpl-")
    os.makedirs(os.path.join(home, "schemacs"))
    open(os.path.join(home, "schemacs", "init.scm"), "w").write(
        '(import (schemacs startup))\n'
        '(import (schemacs frame))\n'
        '(inhibit-startup-screen #t)\n'
        "(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))\n")
    out = drive([M_x, b"eshell", RET, WAIT(b"$ "),
                 b"grep foo AG", TAB, WAIT(b"AGENTS.md")],
                None, settle=2.0, config=home)
    problems = []
    if "Not a list" in out:
        problems.append("TAB completion raised Not a list: %r" % out[-500:])
    screen = screen_of(out)
    if "grep foo AGENTS.md" not in screen:
        problems.append("TAB did not complete AG to AGENTS.md: %r" % screen)
    return problems


CHECKS = {
    "eshell-completion": check_eshell_completion,
    "eshell-redraw": check_eshell_redraw,
    "eshell-grep": check_eshell_grep,
    "magit": check_magit,
    "smerge": check_smerge,
    "buffer-menu": check_buffer_menu,
    "fill-paragraph": check_fill_paragraph,
    "comment-continuation": check_comment_continuation,
    "narrow": check_narrow,
    "disabled-command": check_disabled_command,
    "query-replace": check_query_replace,
    "query-replace-prompt": check_query_replace_prompt,
    "query-replace-pair-default": check_query_replace_pair_default,
    "query-replace-quit": check_query_replace_quit,
    "replace-string": check_replace_string,
    "quoted-insert": check_quoted_insert,
    "overwrite": check_overwrite,
    "insert-file": check_insert_file,
    "dired": check_dired,
    "dired-delete": check_dired_delete,
    "view": check_view,
    "auto-revert": check_auto_revert,
    "winner": check_winner,
    "scratch-eval": check_scratch_eval,
    "find-file-read-only": check_find_file_read_only,
    "find-alternate-file": check_find_alternate_file,
    "revert-buffer": check_revert_buffer,
    "not-modified": check_not_modified,
    "compile": check_compile,
    "wildcards": check_wildcards,
    "pwd": check_pwd,
    "find-file-substitution": check_find_file_substitution,
    "set-fill-column": check_set_fill_column,
    "suspend": check_suspend,
    "resize": check_resize,
    "terminal-restored": check_terminal_restored,
    "quit-signal": check_quit_signal,
    "quit-during-burst": check_quit_during_burst,
    "minibuffer": check_minibuffer,
    "minibuffer-cx-o": check_minibuffer_cx_o,
    "minibuffer-arrows": check_minibuffer_arrows,
    "minibuffer-grows": check_minibuffer_grows,
    "pagedown": check_pagedown,
    "eval-expression": check_eval_expression,
    "debug-on-error": check_debug_on_error,
    "debug-on-quit": check_debug_on_quit,
    "eval-region": check_eval_region,
    "special-mode-keys": check_special_mode_keys,
    "scroll": check_scroll,
    "save": check_save,
    "truecolor": check_truecolor,
    "margins": check_margins,
    "cursor-once": check_cursor_once,
    "save-y-n": check_save_y_n,
    "redisplay": check_redisplay,
    "newline": check_newline,
    "crlf": check_crlf,
    "completions": check_completions,
    "completion-ui": check_completion_ui,
    "completion-tab-tab": check_completion_tab_tab,
    "completion-choose": check_completion_choose,
    "completion-columns": check_completion_columns,
    "completion-window": check_completion_window,
    "completion-width": check_completion_width,
    "star-interactive": check_star_interactive,
    "completion-resize": check_completion_resize,
    "quit-completions": check_quit_after_completion,
    "default-directory": check_default_directory,
    "m-x": check_m_x,
    "cd": check_cd,
    "isearch-highlight": check_isearch_highlight,
    "isearch-ring": check_isearch_ring,
    "isearch-regexp": check_isearch_regexp,
    "font-lock-scheme": check_font_lock_scheme,
    "c-mode": check_c_mode,
    "c-mode-eof-comment": check_c_mode_eof_comment,
    "c-mode-space": check_c_mode_space,
    "c-menu": check_c_menu,
    "options-menu": check_options_menu,
    "describe-face": check_describe_face,
    "search-menu": check_search_menu,
    "groovy-mode": check_groovy_mode,
    "process-output": check_process_output,
    "objc-mode": check_objc_mode,
    "awk-mode": check_awk_mode,
    "java-mode": check_java_mode,
    "scm-open": check_scm_open,
    "prompt-after-delete-other-windows": check_prompt_after_delete_other_windows,
    "isearch-line-end": check_isearch_line_end,
    "occur": check_occur,
    "isearch-multiline": check_isearch_multiline,
    "isearch-scroll": check_isearch_scroll,
    "isearch-highlight-row": check_isearch_highlight_row,
    "quit-after-prefix": check_quit_after_prefix,
    "isearch-quit": check_isearch_quit,
    "region-highlight": check_region_highlight,
    "escape-quit": check_escape_quit,
    "show-paren": check_show_paren,
    "blink-paren": check_blink_paren,
    "show-paren-context": check_show_paren_context,
    "continuation": check_continuation,
    "mode-line-eol": check_mode_line_eol,
    "coding-roundtrip": check_coding_roundtrip,
    "set-coding-system": check_set_coding_system,
    "wide-columns": check_wide_columns,
    "kill-ring": check_kill_ring,
    "osc52": check_osc52,
    "what-cursor": check_what_cursor,
    "goto-line": check_goto_line,
    "write-file": check_write_file,
    "recenter": check_recenter,
    "split": check_split,
    "hscroll": check_hscroll,
    "back-door": check_back_door,
    "splash": check_splash,
    "scratch": check_scratch,
    "comint": check_comint,
    "shell": check_shell,
    "tmm": check_tmm,
    "inf-groovy": check_inf_groovy,
    "switch-buffer": check_switch_buffer,
    "help-bindings": check_help_bindings,
    "metahelp": check_metahelp,
    "describe-key-meta": check_describe_key_meta,
    "help-describe": check_help_describe,
    "indent": check_indent,
    "abbreviate": check_abbreviate,
    "kill-buffer": check_kill_buffer,
    "delete-frame": check_delete_frame,
    "isearch-mark": check_isearch_mark,
    "text-scale": check_text_scale_command,
    "imports": check_imports,
    "load-theme": check_load_theme,
    "completion-scroll": check_completion_scroll,
    "tty-menu": check_tty_menu,
    "tab-line": check_tab_line,
    "comment-commands": check_comment_commands,
    "tab-bar": check_tab_bar,
    "no-display": check_no_display,
}


def main():
    names = sys.argv[1:] or list(CHECKS)
    failed = []
    for name in names:
        if name not in CHECKS:
            print("no such check: %s (have: %s)"
                  % (name, ", ".join(CHECKS)))
            return 2
        PROFILE_T["check"] = name
        problems = CHECKS[name]()
        if problems:
            failed.append(name)
            print("FAIL %s" % name)
            for p in problems:
                print("     %s" % p)
        else:
            print("ok   %s" % name)
    print("%d/%d checks passed" % (len(names) - len(failed), len(names)))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
