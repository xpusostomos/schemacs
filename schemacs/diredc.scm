(define-library (schemacs diredc)
  ;; This library mirrors the part of GNU Emacs's `src/dired.c' that the
  ;; listing is built on: `file-attributes' and the accessors over it,
  ;; `directory-files' and `directory-files-and-attributes'. The file is
  ;; called `dired.c' in Emacs and holds no dired commands at all - the
  ;; mode is `lisp/dired.el', which is `(schemacs dired)' beside
  ;; this library.
  ;;
  ;; The name is `diredc' and not `dired' because Emacs has *both*
  ;; `src/dired.c' and `lisp/dired.el', which would want the same file
  ;; name here; the elisp half keeps the plain name, as `minibuffer.sld'
  ;; keeps it against `minibuf.sld'. A library importing only the file
  ;; primitives should say `(schemacs diredc)'.
  ;;
  ;; `file-attributes' is where the work is. Guile answers a `stat' with
  ;; raw numbers; Emacs answers a *twelve-element list* whose parts have
  ;; shapes of their own, and everything downstream reads those shapes:
  ;; `ls-lisp' formats them, dired puts them in the listing and sorts by
  ;; them. Measured against `emacs -Q --batch' on this machine:
  ;;
  ;;   type=nil nlink=1 uid=0 gid=0
  ;;   atime=(27327 65287 111943 974000)
  ;;   size=13 modes="-rw-r--r--" ninth=t ino=299170 dev=32
  ;;
  ;; File name handler dispatch is wired through `find-file-name-handler'
  ;; as the C's DEFUNs ask it. Not ported, and named rather than faked:
  ;;
  ;;   * `completion-regexp-list', a `minibuf.c' variable this tree does
  ;;     not port (see `(schemacs minibuf)`'s header), so the two
  ;;     completion DEFUNs ignore that half of their contract.
  ;;   * `file-attributes-lessp', the comparison `directory-files''s
  ;;     sorting uses for the newer callers.
  ;;
  ;; One departure is not ours and is named where it is made: Guile
  ;; 3.0.11's `stat:ctimensec' answers the ctime's seconds rather than
  ;; their fractional part, so the status-change time here is right to
  ;; the second and no finer. The cure is outside this tree - storage is
  ;; an opaque smob and the value is not in it - and an FFI `lstat' over
  ;; this platform's `struct stat' would only move the guesswork.

  (import
    ;; `define-custom' - the C variables `cus-start.el' makes
    ;; customizable (see the declaration below).
    (only (schemacs custom) define-custom)
    (scheme base)
    (scheme char)
    ;; The operating system's answer, and the two lookups that turn a
    ;; uid and a gid into names. `lstat' is what `file-attributes' uses:
    ;; the C's `emacs_fstatat (... AT_SYMLINK_NOFOLLOW)'.
    ;; `sort', `string<?' and the `c...r' accessors the argument handling
    ;; reads; `cadr' and friends are `(guile)''s, as elsewhere in the tree.
    (only (guile)
          cadddr caddr cadr cdddr cddddr closedir getgrgid getpwuid logand
          lstat opendir readdir sort string<?
          stat:atime stat:atimensec stat:ctime stat:dev
          stat:gid stat:ino stat:mode stat:mtime stat:mtimensec stat:nlink
          stat:size stat:type stat:uid
          ;; `system-users` and `system-groups` (`dired.c:1147`, `:1168`):
          ;; the C walks `getpwent`/`getgrent` and answers the names.
          getpwent endpwent getgrent endgrent getenv string-prefix?)
    (only (schemacs fileio)
          expand-file-name file-name-as-directory file-symlink-p
          file-directory-p find-file-name-handler)
    ;; the `(HIGH LOW USEC PSEC)' shape `file-attributes' answers a time
    ;; in - `make_lisp_time' is timefns.c's, and lives there
    (only (schemacs timefns) make-lisp-time)
    ;; the same regexp engine `string-match' reads
    (only (schemacs search) string-match)
    ;; `nth` is what every `file-attribute-*` accessor is in Emacs:
    ;; `(nth N ATTRIBUTES)`, and Emacs's `nth` answers nil past the end
    ;; and for nil ATTRIBUTES (which `file-attributes` answers for a file
    ;; that does not exist). `list-ref` raises on both.
    ;; `compare-strings` is what `file-name-completion` compares with, as
    ;; the C's `Fcompare_strings` does.
    (only (schemacs fns) nth compare-strings)
    ;; `file-name-completion` reads `completion-ignore-case` - the C's
    ;; `completion_ignore_case` is that Lisp variable's storage, so a
    ;; Lisp `let` of it reaches the C. It is `minibuf.c`'s variable.
    (only (schemacs minibuf) *completion-ignore-case*)
    ;; `call-with-buffer-local` is how the C's `specbind
    ;; (Qdefault_directory, dirname)` is spelled here: the predicate
    ;; `file-name-completion` calls receives a name *relative* to the
    ;; directory, and the directory is the `default-directory` it
    ;; resolves against. `(schemacs buffer)` imports nothing that could
    ;; come back here.
    (only (schemacs buffer) call-with-buffer-local)
    )

  (export
   *completion-ignored-extensions*
   directory-files
   directory-files-and-attributes
   file-name-completion
   file-name-all-completions
   file-attribute-access-time
   file-attribute-device-number
   file-attribute-group-id
   file-attribute-inode-number
   file-attribute-link-number
   file-attribute-modes
   file-attribute-modification-time
   file-attribute-size
   file-attribute-status-change-time
   file-attribute-type
   file-attribute-user-id
   file-attributes
   file-modes-string
   system-users system-groups
   )

  (begin

    (define-custom *completion-ignored-extensions* (list ".o" "~" ".bin" ".lbin" ".so" ".a" ".ln" ".blg" ".bbl" ".elc" ".lof" ".glo" ".idx" ".lot" ".svn/" ".hg/" ".git/" ".bzr/" "CVS/" "_darcs/" "_MTN" ".fmt" ".tfm" ".class" ".fas" ".lib" ".mem" ".x86f" ".sparcf" ".dfsl" ".pfsl" ".d64fsl" ".p64fsl" ".lx64fsl" ".lx32fsl" ".dx64fsl" ".dx32fsl" ".fx64fsl" ".fx32fsl" ".sx64fsl" ".sx32fsl" ".wx64fsl" ".wx32fsl" ".fasl" ".ufsl" ".fsl" ".dxl" ".lo" ".la" ".gmo" ".mo" ".toc" ".aux" ".cp" ".fn" ".ky" ".pg" ".tp" ".vr" ".cps" ".fns" ".kys" ".pgs" ".tps" ".vrs" ".pyc" ".pyo")
      "Completion ignores file names ending in any string in this list.\nIt does not ignore them if all possible completions end in one of\nthese strings or when displaying a list of completions.\nIt ignores directory names if they match any string in this list which\nends in a slash."
      :type '(repeat (string :format "%v"))
      :group 'dired)
    ;; ^ GNU Emacs's `completion-ignored-extensions' (`dired.c':1206), a
    ;; C variable: "Completion ignores file names ending in any string in
    ;; this list." The C's own default is nil; the list above is the one
    ;; Emacs 31 has at run time, taken from it rather than retyped - it is
    ;; what `dired-font-lock-keywords' builds the `dired-ignored' pattern
    ;; from.


    ;;----------------------------------------------------------------
    ;; The shape of `file-attributes''
    ;;------------------------------------------------------------------

    (define (file-modes-string mode)
      ;; The ten characters `file-attributes'' eighth element is - GNU
      ;; Emacs's `filemodestring' (`lib/filemode.c':154), whose rules are
      ;; `strmode''s (`:82'): the file type, then read, write and execute
      ;; for the owner, the group and everyone else.
      ;;
      ;; Two bits are written as a letter rather than as themselves:
      ;; `setuid' and `setgid' stand where the execute bit is, as `s'
      ;; when it is set and `S' when it is not, and the sticky bit
      ;; likewise as `t' or `T'.
      ;;--------------------------------------------------------------
      (let ((r? (not (= 0 (logand mode #o400))))
            (w? (not (= 0 (logand mode #o200))))
            (x? (not (= 0 (logand mode #o100))))
            (gr? (not (= 0 (logand mode #o040))))
            (gw? (not (= 0 (logand mode #o020))))
            (gx? (not (= 0 (logand mode #o010))))
            (or? (not (= 0 (logand mode #o004))))
            (ow? (not (= 0 (logand mode #o002))))
            (ox? (not (= 0 (logand mode #o001)))))
        (string
         ;; `ftypelet' (`:43'), in the C's own order: the two common ones
         ;; first, then the ones POSIX standardised.
         (case (logand mode #o170000)
           ((#o100000) #\-)             ; regular
           ((#o040000) #\d)             ; directory
           ((#o060000) #\b)             ; block device
           ((#o020000) #\c)             ; character device
           ((#o120000) #\l)             ; symbolic link
           ((#o010000) #\p)             ; fifo
           ((#o140000) #\s)             ; socket
           (else #\?))
         (if r? #\r #\-)
         (if w? #\w #\-)
         (if (not (= 0 (logand mode #o4000)))    ; setuid
             (if x? #\s #\S)
             (if x? #\x #\-))
         (if gr? #\r #\-)
         (if gw? #\w #\-)
         (if (not (= 0 (logand mode #o2000)))    ; setgid
             (if gx? #\s #\S)
             (if gx? #\x #\-))
         (if or? #\r #\-)
         (if ow? #\w #\-)
         (if (not (= 0 (logand mode #o1000)))    ; sticky
             (if ox? #\t #\T)
             (if ox? #\x #\-)))))

    (define (id-name lookup id)
      ;; The name a uid or a gid stands for, or #f when there is no such
      ;; entry - which is when the C answers the number instead.
      ;;--------------------------------------------------------------
      (guard (e (#t #f))
        (let ((entry (lookup id)))
          (and entry
               (let ((name (vector-ref entry 0)))
                 (and (string? name) (< 0 (string-length name)) name))))))

    (define (id-as-name? id-format)
      ;; The C's test: "only pass the extra arg if it is used" - a uid
      ;; is looked up when ID-FORMAT is neither nil nor `integer'.
      ;;--------------------------------------------------------------
      (and id-format (not (eq? id-format 'integer))))

    (define (file-attributes filename . rest)
      ;; GNU Emacs's `file-attributes' (`dired.c':953): "Return a list of
      ;; attributes of file FILENAME. Value is nil if specified file does
      ;; not exist."
      ;;
      ;; The twelve elements are the C's `CALLN (Flist, ...)'
      ;; (`dired.c':1113), in the C's order. The type is read with
      ;; `lstat' - "AT_SYMLINK_NOFOLLOW" - so a symlink answers its
      ;; *target* rather than what it points at.
      ;;--------------------------------------------------------------
      (let* ((id-format (if (pair? rest) (car rest) #f))
             (name (guard (e (#t #f)) (expand-file-name filename))))
        (if (not (string? name))
            #f
            (let ((handler (find-file-name-handler name 'file-attributes)))
              (if handler
                  (if (or (not id-format) (null? id-format))
                      (handler 'file-attributes name)
                      (handler 'file-attributes name id-format))
                  (let ((st (guard (e (#t #f)) (lstat name))))
                    (if (not st)
                        #f
                        (let ((mode (stat:mode st))
                              (type (stat:type st)))
              (list
               ;; 0. "t for directory, string (name linked to) for
               ;; symbolic link, or nil"
               (cond ((eq? type 'symlink) (file-symlink-p name))
                     ((eq? type 'directory) #t)
                     (else #f))
               ;; 1. "Number of links to file."
               (stat:nlink st)
               ;; 2. "File uid as a string or (if ID-FORMAT is `integer'
               ;; or a string value cannot be looked up) as an integer."
               (if (id-as-name? id-format)
                   (or (id-name getpwuid (stat:uid st)) (stat:uid st))
                   (stat:uid st))
               ;; 3. "File gid, likewise."
               (if (id-as-name? id-format)
                   (or (id-name getgrgid (stat:gid st)) (stat:gid st))
                   (stat:gid st))
               ;; 4, 5, 6. "Last access time", "Last modification time",
               ;; "Last status change time", "in the style of
               ;; `current-time'".
               (make-lisp-time (stat:atime st) (stat:atimensec st))
               (make-lisp-time (stat:mtime st) (stat:mtimensec st))
               ;; `stat:ctimensec' is BROKEN in Guile 3.0.11: it returns
               ;; the ctime's *seconds*, not their fractional part, and
               ;; the real one is not reachable - the object is an
               ;; opaque smob, not a struct. Measured on this machine:
               ;; coreutils' `stat -c %z' says 2026-10-03
               ;; 19:31:12.683744438 for /tmp/cttest and Emacs's
               ;; `file-attributes' agrees, while `(stat:ctimensec)'
               ;; answers 1791030672, which is `(stat:ctime)'. The
               ;; sub-second part is therefore zero here, and the ctime
               ;; is right to the second. `-c' in a listing sorts on it,
               ;; so two files whose ctimes differ only below the second
               ;; can come out in the other order.
               (make-lisp-time (stat:ctime st) 0)
               ;; 7. "Size in bytes, as an integer."
               (stat:size st)
               ;; 8. "File modes, as a string of ten letters or dashes
               ;; as in ls -l."
               (file-modes-string mode)
               ;; 9. "An unspecified value, present only for backward
               ;; compatibility" - the C passes `Qt'.
               #t
               ;; 10. "inode number, as a nonnegative integer."
               (stat:ino st)
               ;; 11. "Filesystem device identifier".
               (stat:dev st))))))))))

    (define (file-attribute-type attributes) (nth 0 attributes))
    (define (file-attribute-link-number attributes) (nth 1 attributes))
    (define (file-attribute-user-id attributes) (nth 2 attributes))
    (define (file-attribute-group-id attributes) (nth 3 attributes))
    (define (file-attribute-access-time attributes) (nth 4 attributes))
    (define (file-attribute-modification-time attributes) (nth 5 attributes))
    (define (file-attribute-status-change-time attributes) (nth 6 attributes))
    (define (file-attribute-size attributes) (nth 7 attributes))
    (define (file-attribute-modes attributes) (nth 8 attributes))
    (define (file-attribute-inode-number attributes) (nth 10 attributes))
    (define (file-attribute-device-number attributes) (nth 11 attributes))

    ;;----------------------------------------------------------------
    ;; Reading a directory
    ;;------------------------------------------------------------------

    (define (directory-names directory)
      ;; Every entry of DIRECTORY as `readdir' gives them, `.` and `..`
      ;; included - which is what Emacs's `directory-files' answers and
      ;; what this tree's `(schemacs files)''s `directory-entries'
      ;; deliberately does not, that one being for completion.
      ;;--------------------------------------------------------------
      (let ((port (opendir directory)))
        (if (not port)
            (error "Opening directory" directory)
            (let loop ((acc '()))
              (let ((entry (readdir port)))
                (cond ((eof-object? entry) (closedir port) (reverse acc))
                      (else (loop (cons entry acc)))))))))

    (define (%completion-prefix? file name)
      ;; The prefix test `file_name_completion`'s loop opens with
      ;; (`dired.c:599`, and the case-insensitive arm just above it):
      ;; NAME begins with FILE. A name shorter than FILE is not a match -
      ;; a directory entry cannot complete to more than itself - and
      ;; `completion-ignore-case` folds the comparison, the C reading the
      ;; same variable that is `completion-ignore-case`'s storage.
      ;;--------------------------------------------------------------
      (let ((len (string-length file)))
        (and (>= (string-length name) len)
             (eq? #t (compare-strings name 0 len file 0 len
                                      (*completion-ignore-case*))))))

    (define (%ignored-extension? name directoryp file-len)
      ;; Whether NAME is excluded by `completion-ignored-extensions` -
      ;; the C's two walks (`dired.c:643` for a directory, `:689` for
      ;; anything else). Only the name's tail is compared; a name no
      ;; longer than FILE is an exact match and is never excluded; and
      ;; for a directory only an extension ending in a slash applies,
      ;; the slash itself being not part of the comparison.
      ;;--------------------------------------------------------------
      (and (> (string-length name) file-len)
           ;; Emacs's nil here is either of this tree's two nils:
           ;; `pcomplete--entries` parameterizes `#f` to disable the
           ;; list, and `(car #f)` would raise.
           (let loop ((rest (or (*completion-ignored-extensions*) '())))
             (cond
              ((null? rest) #f)
              ((not (string? (car rest))) (loop (cdr rest)))
              (else
               (let* ((elt (car rest))
                      (n (string-length elt))
                      (ext (if directoryp
                               (and (> n 1)
                                    (char=? (string-ref elt (- n 1)) #\/)
                                    (substring elt 0 (- n 1)))
                               elt)))
                 (if (not ext)
                     (loop (cdr rest))
                     (let ((skip (- (string-length name) (string-length ext))))
                       (if (and (>= skip 0)
                                (eq? #t (compare-strings
                                         name skip (string-length name)
                                         ext 0 (string-length ext)
                                         (*completion-ignore-case*))))
                           #t
                           (loop (cdr rest)))))))))))

    (define (file-name-completion file directory . rest)
      "Complete file name FILE in directory DIRECTORY.
Returns the longest string
common to all file names in DIRECTORY that start with FILE.
If there is only one and FILE matches it exactly, returns t.
Returns nil if DIRECTORY contains no name starting with FILE.

If PREDICATE is non-nil, call PREDICATE with each possible
completion and ignore it if PREDICATE returns nil.

This function ignores some of the possible completions as determined
by the variable `completion-ignored-extensions`, which see."
      ;; GNU Emacs's `file-name-completion` (`dired.c:453`), which is
      ;; `file_name_completion` (`:517`) with ALL-FLAG cleared. The
      ;; `includeall` dance (`:659`, `:726`) is how a directory whose
      ;; every match is an ignored extension still offers them: the
      ;; first match that is *not* excludable throws the excludable ones
      ;; away, and from then on excludable names are skipped.
      ;;
      ;; The predicate is called with the *relative* name, while the
      ;; directory is bound as `default-directory` - the C's
      ;; `specbind (Qdefault_directory, dirname)` at `:539` - which is
      ;; what makes a predicate like `file-exists-p` resolve it.
      ;;
      ;; **Not carried**: `completion-regexp-list` (`:735`), which the
      ;; tree does not port (see `(schemacs minibuf)`'s header), and the
      ;; encoding/decoding comparison (`check_decoded`, `:613`), which
      ;; has no counterpart in a tree whose strings are characters. The
      ;; file-name-handler arms (`:461`-`:480`) are absent for the same
      ;; reason as `file-name-all-completions`'s (none is registered).
      ;;--------------------------------------------------------------
      (let* ((predicate (and (pair? rest) (car rest)))
             (expanded-directory (expand-file-name directory))
             (handler (or (find-file-name-handler
                           expanded-directory 'file-name-completion)
                          (find-file-name-handler file 'file-name-completion))))
        (if handler
            (handler 'file-name-completion file expanded-directory predicate)
            (call-with-buffer-local
             'default-directory expanded-directory
             (lambda ()
           (let* ((dir (file-name-as-directory (expand-file-name directory)))
                  (file-len (string-length file))
                  (fold (*completion-ignore-case*))
                  (names (directory-names dir))
                  (answer
                   (lambda (bestmatch bestmatchsize matchcount)
                     ;; "Return t if the supplied string is an exact
                     ;; match (counting case); it does not require any
                     ;; change to be made" (`:856`).
                     (cond ((not bestmatch) #f)
                           ((and (= matchcount 1) (string=? bestmatch file)) #t)
                           (else (substring bestmatch 0 bestmatchsize))))))
             (let loop ((rest names) (bestmatch #f) (bestmatchsize 0)
                        (matchcount 0) (includeall #t))
               (cond
                ((null? rest) (answer bestmatch bestmatchsize matchcount))
                ((not (%completion-prefix? file (car rest)))
                 (loop (cdr rest) bestmatch bestmatchsize matchcount includeall))
                (else
                 (let* ((name (car rest))
                        (directoryp (file-directory-p (string-append dir name)))
                        (canexclude
                         (or (and directoryp
                                  (or (string=? name ".") (string=? name "..")))
                             (%ignored-extension? name directoryp file-len))))
                   (cond
                    ((and (not includeall) canexclude)
                     ;; "We're not including all files and this file can
                     ;; be excluded."
                     (loop (cdr rest) bestmatch bestmatchsize matchcount
                           includeall))
                    (else
                     (let* ((flip (and includeall (not canexclude)))
                            ;; "Throw away any previous excludable match
                            ;; found."
                            (bestmatch (if flip #f bestmatch))
                            (bestmatchsize (if flip 0 bestmatchsize))
                            (matchcount (if flip 0 matchcount))
                            (includeall (if flip #f includeall))
                            (candidate (if directoryp
                                           (string-append name "/")
                                           name)))
                       (if (and predicate (not (predicate candidate)))
                           (loop (cdr rest) bestmatch bestmatchsize
                                 matchcount includeall)
                           (let ((matchcount (+ matchcount
                                                (if (<= matchcount 1) 1 0))))
                             (cond
                              ((not bestmatch)
                               (loop (cdr rest) candidate
                                     (string-length candidate) matchcount
                                     includeall))
                              (else
                               (let* ((compare (min bestmatchsize
                                                    (string-length candidate)))
                                      (cmp (compare-strings
                                            bestmatch 0 compare
                                            candidate 0 compare fold))
                                      (matchsize (if (eq? cmp #t)
                                                     compare
                                                     (- (abs cmp) 1)))
                                      ;; The case-insensitive tie-break
                                      ;; (`:815`-`:856`): prefer a
                                      ;; candidate that matches the text
                                      ;; as typed. `directoryp` is the
                                      ;; slash the candidate may carry.
                                      (bestmatch
                                       (if (and fold
                                                (or (and (= matchsize
                                                           (string-length candidate))
                                                         (< (+ matchsize
                                                               (if directoryp 1 0))
                                                            (string-length bestmatch)))
                                                    (and (eq? (= matchsize
                                                                 (string-length candidate))
                                                              (= (+ matchsize
                                                                    (if directoryp 1 0))
                                                                 (string-length bestmatch)))
                                                         (eq? #t (compare-strings
                                                                  candidate 0 file-len
                                                                  file 0 file-len #f))
                                                         (not (eq? #t (compare-strings
                                                                       bestmatch 0 file-len
                                                                       file 0 file-len #f))))))
                                           candidate
                                           bestmatch)))
                                 (if (and (<= matchsize file-len)
                                          (not includeall)
                                          ;; "If `completion-ignore-case'
                                          ;; is non-nil, don't
                                          ;; short-circuit because we want
                                          ;; to find the best possible
                                          ;; match *including* case
                                          ;; differences."
                                          (or (not fold) (= matchsize 0))
                                          ;; "The return value depends on
                                          ;; whether it's the sole match."
                                          (> matchcount 1))
                                     (answer bestmatch matchsize matchcount)
                                     (loop (cdr rest) bestmatch matchsize
                                           matchcount includeall))))))))))))))))))))

    (define (file-name-all-completions file directory)
      ;; GNU Emacs's `file-name-all-completions` (`dired.c:486`), which
      ;; is `file_name_completion` (`:517`) with ALL-FLAG set: "Return a
      ;; list of all completions of file name FILE in directory
      ;; DIRECTORY. These are all file names in directory DIRECTORY
      ;; which begin with FILE."
      ;;
      ;; **With ALL-FLAG the C includes every match**: the
      ;; `completion-ignored-extensions` filtering sits inside
      ;; `(if (!all_flag) ...)` (`dired.c:635`) and never runs, and
      ;; neither does the "." / ".." exclusion - measured on Emacs 31.1,
      ;; `(file-name-all-completions "" DIR)` answers `./` and `../`
      ;; and a `.o` file. What remains is the prefix test, the trailing
      ;; slash on a directory, and the C's order: each match is consed
      ;; as `readdir` yields it (`:800`), so the answer is the *reverse*
      ;; of the readdir order and is not sorted.
      ;;
      ;; The prefix test is `%completion-prefix?`'s, so
      ;; `completion-ignore-case` folds it as it folds
      ;; `file-name-completion`'s - the C reads the same variable in both.
      ;;--------------------------------------------------------------
      (let* ((expanded-directory (expand-file-name directory))
             (handler (or (find-file-name-handler
                           expanded-directory 'file-name-all-completions)
                          (find-file-name-handler
                           file 'file-name-all-completions))))
        (if handler
            (handler 'file-name-all-completions file expanded-directory)
            (let* ((dir (file-name-as-directory expanded-directory))
                   (names (directory-names dir)))
              (let loop ((rest names) (acc '()))
                (cond ((null? rest) acc)
                      ((not (%completion-prefix? file (car rest)))
                       (loop (cdr rest) acc))
                      (else
                       (let* ((name (car rest))
                              (full (string-append dir name))
                              (shown (if (file-directory-p full)
                                         (string-append name "/")
                                         name)))
                         (loop (cdr rest) (cons shown acc))))))))))

    (define (directory-files directory . rest)
      ;; GNU Emacs's `directory-files' (`dired.c:379`): "Return a list of
      ;; names of files in DIRECTORY." FULL makes the names absolute;
      ;; MATCH keeps only the names whose non-directory part matches a
      ;; regexp; NOSORT leaves the order alone; and COUNT stops after
      ;; that many names - *before* the sort.
      ;;--------------------------------------------------------------
      (let* ((full (and (pair? rest) (car rest)))
             (match (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (nosort (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                          (caddr rest)))
             (count (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                         (pair? (cdddr rest)) (cadddr rest)))
             (expanded (expand-file-name directory)))
        (let ((handler (find-file-name-handler expanded 'directory-files)))
          (if handler
              (handler 'directory-files expanded full match nosort count)
              (let* ((dir (file-name-as-directory expanded))
                     (names (directory-names dir))
                     (keep (let loop ((rest names) (acc '()))
                             (cond ((null? rest) (reverse acc))
                                   ((and count (integer? count)
                                         (<= count (length acc)))
                                    (reverse acc))
                                   ((and match
                                         (not (string-match match (car rest))))
                                    (loop (cdr rest) acc))
                                   (else
                                    (loop (cdr rest) (cons (car rest) acc))))))
                     (out (if full
                              (map (lambda (n) (string-append dir n)) keep)
                              keep)))
                ;; NOSORT answers reverse readdir order, as the C's
                ;; `directory_files_internal' does.
                (if nosort (reverse out) (sort out string<?)))))))

    (define (directory-files-and-attributes directory . rest)
      ;; GNU Emacs's `directory-files-and-attributes' (`dired.c':407):
      ;; "Return a list of names of files and their attributes ... of the
      ;; form ((FILE1 . FILE1-ATTRS) (FILE2 . FILE2-ATTRS) ...)".
      ;; The arguments are `directory-files'' with ID-FORMAT inserted
      ;; before COUNT, which is the C's own order.
      ;;--------------------------------------------------------------
      (let* ((full (and (pair? rest) (car rest)))
             (match (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (nosort (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                          (caddr rest)))
             (id-format (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                             (pair? (cdddr rest)) (cadddr rest)))
             (count (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                         (pair? (cdddr rest)) (pair? (cddddr rest))
                         (car (cddddr rest))))
             (expanded (expand-file-name directory)))
        (let ((handler (find-file-name-handler
                        expanded 'directory-files-and-attributes)))
          (if handler
              (handler 'directory-files-and-attributes expanded
                       full match nosort id-format count)
              (let* ((dir (file-name-as-directory expanded))
                     (names (apply directory-files directory
                                   (list full match nosort count))))
                ;; the attributes are read from the *full* name whatever
                ;; FULL says - which is what the C does, reading each
                ;; entry with the directory's file descriptor.
                (map (lambda (name)
                       (cons name
                             (file-attributes
                              (if full
                                  name
                                  (string-append dir name))
                              id-format)))
                     names))))))

    ;;----------------------------------------------------------------
    ;; `system-users` and `system-groups` (`dired.c:1147`, `:1168`)
    ;;------------------------------------------------------------------
    ;;
    ;; The C conses each name as it walks `getpwent`/`getgrent`, so the
    ;; list is in *reverse* enumeration order; the loop below does the
    ;; same and reverses nothing. Guile answers the pieces as vectors:
    ;; the passwd entry's name is element 0, the group entry's too -
    ;; measured on this machine (`#("root" "x" ...)`).
    ;;--------------------------------------------------------------

    (define (system-users)
      "Return a list of user names currently registered in the system."
      (let loop ((users '()))
        (let ((entry (getpwent)))
          (if entry
              (loop (cons (vector-ref entry 0) users))
              (begin (endpwent)
                     ;; "At least current user is always known": the
                     ;; C's fallback is `user-real-login-name`, which
                     ;; is `editfns.scm`'s and above this library; the
                     ;; environment is the same answer here.
                     (if (null? users)
                         (list (or (getenv "USER") ""))
                         users))))))

    (define (system-groups)
      "Return a list of user group names currently registered in the system."
      (let loop ((groups '()))
        (let ((entry (getgrent)))
          (if entry
              (loop (cons (vector-ref entry 0) groups))
              (begin (endgrent) groups)))))

    ))
