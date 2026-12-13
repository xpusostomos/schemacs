# The "not ported" audit — findings and a phased plan (2026-12-12)

Chris asked for every `not ported` claim in the tree to be checked, split
into what can now be ported and what cannot, and for a plan.

## Scope and method

- `grep -rn "not ported" schemacs --include=*.scm` → **478 lines in 122
  files**. (`"not carried"` → 411 lines in 139 files. That is a different
  vocabulary — deliberate representation/policy departures — and is not
  the subject here; it is audited only where a note misuses it.)
- Every line was read. Each backticked name was checked for a top-level
  definition in the tree, and every named `.el` package for a ported
  library. Contexts were read for the high-leverage claims (the runtime
  `error` sites, and every claim whose dependency is known to have
  landed).
- 69 sites signal at run time (`(error … "not ported")` or a seam default
  that does). The rest are comments/headers.

> **Progress (2026-12-12).** Phase 0's twenty live defects are done
> (items 1-20): the last batch closed 1, 6, 14, 15 and 18 and made the
> stale notes of 13, 16, 17, 19 and 20 true - see `DEPARTURES.md`'s
> same-date section. What remains of Phase 0 is step 2's bulk
> comment sweep, step 3's `tools/scan-not-ported.scm` and the
> external-directory clash census, and step 4's wildcards pty check.

## Headline

The phrase is no longer a reliable map of what is missing. It has three
distinct meanings in this tree, and they are interleaved:

1. **Stale** — the thing (or its dependency) was ported later and the
   note was never revisited. **This is now the largest class.** Some of
   these are live bugs: a seam default that still raises although the
   real function exists, or a feature gated off because a note says
   "not ported".
2. **A genuine gap** — a real Emacs function/package with no
   counterpart. These split cleanly by size, and many are cheap.
3. **A deliberate omission** — policy or an absent platform (unibyte
   buffers, w32/NS arms, EPG, D-Bus, daemon, bidi/composition, touch).
   These must keep saying so, but should say *why*, not "not ported".

The most valuable first move is therefore not porting anything new: it is
**a sweep that makes the phrase true again**, because several features
are switched off for a reason that stopped being true months ago.

## Live defects found by the audit (each verified)

These are not notes: the behaviour is wrong today.

1. **TAB completion is dead behind a seam nobody installs.**
   `schemacs/indent.scm:162-177` still defaults
   `*completion-at-point-function*` to `(error "completion-at-point is not
   ported")`, but `completion-at-point` has existed since the
   region-completion pass. Nothing installs the seam (checked: only
   `imports.scm` mentions it), so `tab-always-indent` = `complete` (and
   any `indent-for-tab-command` completion arm) raises instead of
   completing. Fix: `minibuffer.scm` installs the real function at load,
   and the default's text is deleted.
2. **`magit-which-function` always signals.**
   `magit-base.scm:1347`. `which-func.el` is ported. Fix: port the
   three-line body (`imenu--index-alist` reset, then `which-function`),
   importing from `(schemacs progmodes which-func)`.
3. **Magit's region highlighting never highlights a hunk.**
   `magit-region-highlight-hook` is `define-custom`'d **twice**
   (`magit-section.scm:2709`, `magit-mode.scm:482`), both with an empty
   standard and a note saying magit-diff is not ported — but
   `magit-diff-update-hunk-region` exists. Emacs's standard is
   `(list #'magit-diff-update-hunk-region)`. The duplicate definition is
   itself a defect (`loadup-tests`' clash census only walks
   `schemacs/editor`, so external libraries never get that check). Fix:
   one declaration (magit-mode's, its Emacs home), the real standard
   installed by magit-diff as it loads, and a census check extended to
   `external/magit`.
4. **`comint` output has no ANSI colours.**
   `comint.scm:2680` sets `*comint-output-filter-functions*` to Emacs's
   list *less* `ansi-color-process-output`, with a comment saying
   ansi-color is not ported. `schemacs/ansi-color.scm` is whole. Fix:
   add it.
5. **`occur-mode-map` is missing the error-navigation keys.**
   `n`/`p` (`next-error-no-select`/`previous-error-no-select`), `l`
   (`recenter-current-error`) and `C-c C-f` (`next-error-no-select`-ish
   per Emacs) are absent because `next-error` "is not ported" — it has
   been since the compile pass. `c`/`e` stay out (clone-buffer and
   occur-edit-mode are separate work).
6. **Custom's file widget does not complete.**
   `wid-edit.scm:4339` sets `:completions #f` because
   `completion-file-name-table` is missing. That table is the one piece
   of `minibuffer.el` this tree re-implemented elsewhere under another
   name (`file-name-completion-table`, `files.scm:2311`). Port the Emacs
   name in minibuffer.scm (its Emacs home) over the same machinery, set
   the widget's `:completions`, and let `read-file-name` use it too so
   there is one table.
7. **Custom prints long values without pretty-printing**, `Browse URL`
   and `Find Library` buttons signal, and the "print" widget uses the
   wrong printer — all because `pp`, `princ` and `browse-url` are called
   "not ported" (`wid-edit.scm:424, 2785, 4683`; `cus-edit.scm:5923`).
   All three are ported now (`core/pp.scm`, `print.scm`,
   `net/browse-url.scm`).
8. **Dired's literal-newline warning cannot be suppressed and has no
   buttons** because `warnings` is described as "one `display-warning`
   that messages the text" (`dired.scm:3266`). `(schemacs core warnings)`
   is now the whole `warnings.el`, buffer, suppress buttons and
   `warning-suppress-types` included; `dired-revert`'s suppression could
   also be carried.
9. **`find-file` cannot visit wildcards** (`files.scm:993` says
   wildcards are not ported) although `file-expand-wildcards` is here.
   Emacs's `find-file-noselect` WILDCARDS arm and `find-file`'s list arm
   are the work; `find-file-read-args` must return the wildcard flag.
10. **`help-for-help`'s variable-pitch branch is off** because
    `variable-pitch-mode` is missing (`help-macro.scm:50`,
    `help.scm:1538`) — but `face-remap.scm` is ported; the mode is four
    lines of `face-remap.el` and the `variable-pitch` face already
    exists.
11. **Magit's commit-hook helpers still signal** though `server.el` is
    ported (`magit-git.scm:5047, 5051`): `magit--client-message` can be
    ported verbatim (`server-quote-arg`, `server-clients`,
    `server-send-string` all exported). `magit-run-git-hook` needs the
    hook-by-name lookup; a hook registry is the tree's stand-in for
    `intern`/`boundp`/`symbol-value` (see below).
12. **Magit's Wiplog group is permanently hidden** (`magit-log.scm:908`
    says magit-wip is not ported; it is). The transient's
    `:if-non-nil magit-wip-mode` path already handles a `:global` mode's
    `default-value`.
13. **cc-engine's whitespace debug faces are off** because `facep` "is
    not ported" (`cc-engine.scm:1044`); `facep` is in `faces.scm`. Only
    the `c-is-sws-face`/`c-in-sws-face` variables need carrying (nil
    unless debug).
14. **`mule-diag` hand-rolls its printers** because "`princ` and
    `standard-output` are not ported" (line 7) though both exist, and it
    claims "there are no subprocesses" (line 26) though `process.scm`
    exists — so its process-coding-system block can be ported.
15. **`tooltip.scm` and `files.scm:1137` still justify omissions with
    "there are no subprocesses"**; the process layer landed 2026-11-27.
    `tooltip-process-prompt-regexp`-style helpers and
    `process-query-on-exit-flag` can be real.
16. **`paragraphs`' hard-newline note** (`paragraphs.scm:24`) says
    `set-hard-newline-properties` is not ported; it is, in
    `simple.scm`. What is genuinely missing is the `use-hard-newlines`
    *mode* — the note should say that.
17. **`fill`'s three "not ported" notes are all stale**
    (`fill.scm:25` `char-category-set`, `:30` `invisible-p`, `:2761`
    `comment-valid-prefix-p`): all three exist, so `do-auto-fill`'s
    comment-prefix validation can be the C's again.
18. **`imenu`'s default guess** (`imenu.scm:605`) says
    `thing-at-point` is not ported; `thingatpt.scm` is whole.
19. **`newcomment`'s `combine-change-calls`** (`newcomment.scm:1470`)
    is genuinely missing (replace.el), and unlike the others is cheap —
    but the note should not claim a bigger absence than it is.
20. **`dired.scm`'s file header is badly stale**: it lists print,
    compress, chmod, copy/rename, subdirectories and dir-locals as
    missing; all landed. A header that overstates is as expensive as one
    that understates.

## Verified stale claims (comments, no behaviour change)

These were checked and the named thing (or its dependency) exists; the
notes should be corrected or deleted. Representative list, grouped:

- **`ding`** — ported in `dispnew.scm`; 15+ notes still say otherwise
  (`transient.scm:5033`, `compile.scm:2671`, `help.scm:1549`,
  `help-macro.scm:22`, `cmds.scm:292`, `map-ynp.scm:287`,
  `cc-defs.scm:230`, `cc-vars.scm:1616`, `cc-styles.scm:22/338`,
  `cc-engine.scm:111`, `keyboard.scm:1680/1976`, …). Where the note
  describes a *suppressed* ding, the ding can now be issued.
- **`which-function`, `thing-at-point`, `completion-at-point`,
  `occur`, `next-error`, `pp`, `indent-pp-sexp`, `princ`,
  `standard-output`, `browse-url`, `make-obsolete-variable`,
  `ansi-color(-process-output)`, `substitute-command-keys`,
  `write-region`, `window-state-get`, `set-hard-newline-properties`,
  `char-category-set`, `invisible-p`, `comment-valid-prefix-p`,
  `facep`, `ignore-errors`, `indent-according-to-mode`,
  `uniquify-buffer-name-style`, `warning-suppress-types`, `top-level`,
  `pop-up-frames`, `help--help-screen`,
  `customize-package-emacs-version-alist`, `parse-time-string`,
  `git-rebase-current-line`, `magit-wip-mode`, `magit-diff`** — all
  present in the tree; the claiming note is stale (sites in the
  appendix).
- **Magit headers and comments dated before the port completed**:
  `magit-section.scm` (magit-diff "not ported"),
  `magit-diff.scm:3662/3665` (git-rebase/magit-blame),
  `magit-extras.scm:187` (magit-submodule), `magit-git.scm:5019`
  (server.el), `magit-base.scm:50` (which-func), `magit-log.scm`
  (wiplog), and the "seam not installed" prose where `magit-all` now
  installs the seam.
- **cc comments dated before the mode landed**: `cc-engine.scm:5963`
  (`c-before-after-change-check-c++-modules` exists), `:13495`
  ("cc-mode is not ported yet"), `:13670/:14089/:14203` ("change hooks
  are not ported yet"), `cc-engine.scm:6648` ("cc-fonts is not
  ported").
- **`dired.scm:43`** (dir-locals not ported), `dired.scm:836`
  (`make-obsolete-variable`), `dired.scm:2512/2522` (dired-goto-subdir),
  `dired.scm:1657` (`line-move` — genuinely missing, note accurate),
  `dired.scm:5108` (dired-x — genuine).
- **`files.scm:993`** (wildcards — premise stale), `files.scm:2639`
  (`minibuffer-maybe-quote-filename` — genuine, small).
- **`menu-bar.scm:2168`** (indent-according-to-mode),
  `menu-bar.scm:1689` (uniquify variable).
- **`view.scm:363/393`** (pop-to-buffer/pop-up-frames): re-check when
  the view window-setup is next touched.
- **`autorevert.scm:850`** (vc) — genuine.
- **`core/shorthands.scm:144`** (`unintern`/obarrays) — genuine, but
  the omission could be implemented over the tree's registries.

## Genuine gaps, by tier

Sizes are the Emacs source's, which is the honest estimate for this
tree (translate + test ≈ 1.2×).

### Tier 1 — primitives and small shared functions (one sitting each)

| item | Emacs home | size | unblocks |
|---|---|---|---|
| `make-keymap`, `define-prefix-command` | keymap.c | ~80 | `define-keymap :prefix/:full`, menu/magit maps, `make-sparse-keymap`'s sibling |
| `font-lock-keywords-alist` + `font-lock-add/remove-keywords MODE` | font-lock.el | ~150 | package registration of keywords; removes a runtime error |
| `locate-library` | subr.el/lread.c | ~60 | wid-edit's library button; `finder`, `find-func` |
| `window-line-height` | xdisp.c | ~80 | view's register arm, ediff |
| `line-move` | simple.el | ~150 | dired's `dired-movement-style`, logical-line commands |
| `variable-pitch-mode` | face-remap.el | ~40 | help-for-help's option, `variable-pitch` text |
| `set-time-zone-rule` | timefns.c | ~60 | env.scm's TZ arm; encode-time without a process-wide setenv |
| `keyboard-escape-quit` | simple.el | ~40 | menu-bar's “cancel” arm, transient's C-g story |
| `kill-current-buffer` | simple.el | ~10 | comint/dired `z`, magit |
| `dolist-with-progress-reporter` | subr.el | ~30 | cus-edit's populate loop |
| `combine-change-calls` | replace.el | ~80 | newcomment, python/indent ports later |
| `completion-file-name-table` | minibuffer.el | ~120 | Custom file widget, file completion unification |
| `face-valid-attribute-values` | faces.el | ~120 | Customize's face editor |
| `normal-erase-is-backspace-mode` | simple.el | ~80 | cc-mode's modeline/keys, terminal DEL handling |
| `minibuffer-maybe-quote-filename` | simple.el | ~20 | file-name history |
| `overlay-arrow-variable-list` walk | xdisp.c | ~60 | overlay arrows (next-error, ediff, debugger) |
| `unintern` (registry-based) | lread.c | ~40 | shorthands |
| hook registry (`intern`/`boundp`/`symbol-value` for hooks) | — | ~80 | `magit-run-git-hook`, any hook-by-name caller |
| `make-indirect-buffer` | buffer.c | ~350 | ediff region/window comparisons, magit-ediff indirect buffers |

### Tier 2 — small packages (100–700 lines; each its own library)

`string-edit.el` (~200), `timezone.el` (~350), `reporter.el` (~250),
`format.el` (~150), `register.el` (~500), `sort.el` (~350),
`tmm.el` (~350), `follow.el` (~300), `find-func.el` (~600),
`finder.el` (~300), `facemenu.el` (~500), `dired-x.el` (omit-mode and
the readin extras, ~900), `hideshow.el` (~800), `reveal-mode.el`
(~150), `isearchb.el` (~200), `visual-wrap.el` (~120), `mailcap.el`
(~900), `xdg.el` (~250), `shell.el` (~700), `electric-indent-mode`
(electric.el is here; the mode wiring is ~200), `delete-selection-mode`
(delsel.el ~250). These remove, in order of user-visible value:
shell buffers, tmm keyboard menu access, sort commands, register
storage and view's register keys, `dired-omit-mode`, hideshow in C
modes, terminal/echo reveal, mail attachment guesses, `xdg-open` for
dired, Custom's colour picker and library/finder buttons.

### Tier 3 — medium subsystems (each a pass of its own)

- **`project.el`** (~2,000; Emacs 31): dired's project-relative name,
  magit's project grouping, `project-switch-project`.
- **`diff-mode.el`** (~2,300) + `track-changes.el`: magit-diff's four
  seams, diff refinement faces, `diff-add-log-current-defuns`; also the
  honest home for `diff-use-labels` etc.
- **`abbrev.el`** (~1,200): cc-mode's abbrev tables, `abbrev-mode` in
  mode bodies.
- **Terminal mouse** (`xterm-mouse-mode`, term/xterm.el + term.c):
  makes the terminal a first-class front end for mouse (occur clicks,
  dired, magit, mode-line).
- **`man.el`** (~1,200) and a pager viewer: transient's man pages.
- **`make-indirect-buffer`** if not taken in Tier 1, then ediff's
  region/window commands and magit-ediff's indirect path.

### Tier 4 — large packages (decision required before any work)

- **`vc.el` / `vc-dispatcher` / `vc-git` / `vc-hooks`** (~6,000+):
  unblocks ediff-vers' vc arms, autoverert's vc refresh, smerge's
  `vc-next-conflict`, dired's vc seams, magit-extras' three seams.
- **`info.el`** (~5,000 + dir files): help links, Custom/tutorial/
  transient manuals, `C-h i`.
- **`message.el` + `sendmail.el`** (~4,000): only `magit-request-pull`
  needs it today.
- **`edebug`, `elp`, `which-key`, `ivy`, `org`, `gravatar`,
  `all-the-icons`/`nerd-icons`, `forge`, `anything`, `bookmark+`,
  `ps-print`, `eww`, `url-handler-mode`, `compose-mail`** — external or
  interactive packages; each named in a handful of notes.

## Deliberate omissions that must stay (with better wording)

- unibyte strings/buffers → `decode-coding-region`/`encode-coding-region`,
  `string-glyph-split`'s coding arm.
- composition/bidi → glyph composition, bidi reordering.
- EPG/GPG, Secrets (D-Bus), plstore — Auth-source's remaining backends.
- w32/NS/Cygwin arms; X11-only `x-change-window-property`, x-dnd.
- daemon mode, touch/input methods, xwidgets, TRAMP/remote files,
  connection-local variables.
- Info-dependent tooltips/menus until Info is ported.

These should read “not carried: <policy reason>” (or point at
DEPARTURES.md) rather than “not ported”, so the audit's signal stays
clean.

## The plan

### Phase 0 — make the phrase true (no new packages; ~2 sessions)

1. Fix the 20 live defects above, each with a test where behaviour
   changed. Order: the seam bugs first (1, 2, 3, 5, 6), then the
   feature restorations (4, 7–13), then the misplaced-wording sites.
2. Sweep the stale comments and file headers (`dired.scm`, the Magit
   headers, the cc comments, `mule-diag`, `tooltip`, `files`), replacing
   “X is not ported” with either nothing, “X is not loaded yet” (for a
   seam), or “not carried: reason”.
3. Add `tools/scan-not-ported.scm`: for each `not ported` line, extract
   the backticked name/package, ask the tree whether a definition exists
   (and the module registry whether a library exists), and print
   `file:line plausible-stale|genuine|package`. Gate it in
   `tools/run-suites.py` as a *report* (not a failure) so the list can
   be re-run cheaply after every batch. Extend the clash census to
   `schemacs/external/**` (it would have caught the duplicate
   `magit-region-highlight-hook`).
4. Verification: the right-sized suites for every file touched, then the
   full battery (shared primitives are touched: minibuffer, font-lock,
   occur/replace, dired, faces). The pty battery alone afterwards; add
   one pty check for `C-x C-f` wildcards and one for comint colour if
   feasible in a pty.

### Phase 1 — Tier 1 primitives (~4–6 sessions, bottom-up)

Order chosen by dependency and leverage:

1. keymap primitives (`make-keymap`, `define-prefix-command`) — smallest,
   and `define-keymap`'s two errors go away.
2. hook registry; then `magit-run-git-hook`/`magit--client-message` can
   be finished (the registry is also the answer for any future
   `boundp`/`symbol-value` over hooks).
3. `locate-library`, `find-func`, `finder` (the second and third build on
   the first).
4. `line-move`, `kill-current-buffer`, `keyboard-escape-quit`,
   `dolist-with-progress-reporter`, `combine-change-calls`,
   `minibuffer-maybe-quote-filename`, `normal-erase-is-backspace-mode`.
5. `window-line-height`, `overlay-arrow` walk, `set-time-zone-rule`.
6. `variable-pitch-mode`, `face-valid-attribute-values`.
7. `completion-file-name-table` + one-table unification, Custom's file
   widget.
8. `font-lock-keywords-alist` + the MODE arm.
9. `make-indirect-buffer` (its own pass; ediff/magit-ediff tests after).

Each item: port into its Emacs-mirroring library, add a measured test
group, update the stale note, regenerate `imports.scm`, compile. Tier 1
is shared, so the battery is the gate at each batch boundary.

### Phase 2 — Tier 2 packages, by user-visible value (~6–8 sessions)

Order: `shell.el` (a real shell buffer is the largest everyday gain),
`sort.el`, `tmm.el`, `dired-x`'s omit-mode, `hideshow`, `register`,
`follow`, `reveal-mode`, `isearchb`, `visual-wrap`, `string-edit`,
`timezone`, `reporter`, `format`, `facemenu`, `xdg`, `mailcap`,
`find-func`/`finder` (if not Phase 1), `delete-selection-mode`,
`electric-indent-mode`.

Two of these (`shell.el`, `electric-indent-mode`) touch shared typing
behaviour; run the full battery and the pty battery, and add pty checks
(`M-x shell` runs a command; RET in a C buffer re-indents).

### Phase 3 — Tier 3 subsystems (each needs its own approved plan)

`project.el`; `diff-mode` + `track-changes`; `abbrev`; terminal mouse;
`man`; then ediff's region/window commands and magit-ediff's indirect
buffers on top of Tier 1's primitive.

### Phase 4 — Tier 4 decisions

Present `vc` and `Info` as scoped projects (size, seams removed,
tests); hold `message.el`, EPG and the UI packages until something
concrete needs them.

## Risks and method notes

- **A stale note is a bug factory.** Three of the live defects here were
  created by a *correct* port landing without its old note being
  revisited; the note then gated a feature off. The scanner in Phase 0
  is the cheap defence.
- **Do not trust a note's premise without checking the primitive.** Two
  notes claimed `file-expand-wildcards` and `princ` were missing while
  they sat in the tree.
- **`'()` is true, `#f` is not `'()`**: several of these integrations
  will hit the existing class; use the file's `%non-nil` helper.
- **A parameter is set by calling it**, and a `define-custom`'s standard
  must be installed after the procedures it names exist (magit's hunk
  hook is exactly this shape: declare, then install, the
  `magit-quit-merge-hook` pattern).
- **The full battery is for shared primitives**; Phase 1's batches are
  shared, Phase 2's packages are mostly not.
- **The pty battery runs alone.** Phase 0's behaviour changes deserve
  checks; Phase 2's shell and electric-indent need them.

## Appendix — every stale site verified (file:line)

`indent.scm:165-177`; `keyboard.scm:1680,1976,3979`;
`cmds.scm:292`; `help.scm:1549`; `help-macro.scm:22`;
`transient.scm:5033`; `compile.scm:2671`; `map-ynp.scm:287`;
`cc-defs.scm:230`; `cc-vars.scm:1616`; `cc-styles.scm:22,338`;
`cc-engine.scm:111,1044,5963,6648,13495,13670,14089,14203`;
`cus-edit.scm:5923`;
`wid-edit.scm:424,2785,4683`; `menu-bar.scm:1689,2168`;
`dired.scm:43,836,2512,2522,3266`; `files.scm:993`;
`newcomment.scm:1470`(genuine); `replace.scm:1756`;
`isearch.scm:1067`; `paragraphs.scm:24`; `fill.scm:25,30,2761`;
`imenu.scm:605`; `international/mule-diag.scm:7,26`;
`debug.scm:169`;
`frame.scm:1896`; `comint.scm:12,13,29`; `time-date.scm:63`;
`magit-base.scm:50,1347`; `magit-git.scm:5019,5047,5051`;
`magit-section.scm:2717`; `magit-mode.scm:482`; `magit-log.scm:908`;
`magit-diff.scm:3662,3665`; `magit-extras.scm:187`;
`tooltip.scm:33,431`; `files.scm:1137`; `auth-source.scm` (deliberate);
`with-editor.scm:739-745` (deliberate).

(Where a site is listed without “genuine”, the named dependency exists
and the note is stale.)

## Progress, 2026-12-13

Phase 0 is done as far as this pass takes it (the stale-comment sweep
is ongoing and the two tools report). Phase 1: items 1-3 and the small
window/zone file-name items done - see AGENTS.md's handoff of this date.
`locate-library` is in (item 3's primitive); `find-func`/`finder` are
deferred with a reason. `line-move` was already ported; the dired
movement-style port is what remained of item 4's first entry.
