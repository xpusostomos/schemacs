(define-library (schemacs progmodes grep)
  ;; A partial port of GNU Emacs's `lisp/progmodes/grep.el'.
  ;;
  ;; Ported: the ignore options and histories, `grep-files-aliases`,
  ;; `grep--filter-list-by-dir`, `grep-find-ignored-files`,
  ;; `rgrep-find-ignored-directories`, `grep-read-files--default`,
  ;; `grep-read-files`; the grep option defaults and
  ;; `grep-compute-defaults` (`grep-apply-setting`, `grep-probe`,
  ;; `grep-hello-file`, `grep-command`/`grep-template`/the find
  ;; template/`grep-highlight-matches`); and the grep mode and
  ;; compilation integration - `grep-mode`, `grep-mode-map`,
  ;; `grep-process-setup`, `grep-exit-message`, `grep-filter`,
  ;; `grep--heading-filter`, the grep faces/variables and the regexp
  ;; table - so Eshell's `grep` opens a real `*grep*` buffer.
  ;;
  ;; **Not ported**: the grep commands (`grep`, `lgrep`, `rgrep`,
  ;; `grep-find`, `zrgrep`), `grep-edit-mode`,
  ;; `grep-mode-tool-bar-map` (the compilation bar stands in),
  ;; `grep-mode-font-lock-keywords` (the compilation keywords stand in),
  ;; `grep-find-abbreviate-properties`/`grep-find-toggle-abbreviation`
  ;; and the `outline-search-function` integration of headings.
  ;;
  ;; **Named departures**: `find-name-arg` is `find-dired.el`'s
  ;; defcustom and lives here as `*find-name-arg*` because find-dired.el
  ;; is not ported; `grep-hello-file`'s local arm uses a temporary file
  ;; with a "Copyright" line instead of `data-directory'/HELLO (this
  ;; tree has no `data-directory'); the Solaris `grep` probe and the
  ;; Windows quoting arms are absent (`system-configuration` and
  ;; `system-type` are GNU/Linux constants here).
  ;;
  ;; **Representation departures**: the two history variables are
  ;; `<history>` records rather than lists, as every history is here;
  ;; `grep-find-ignored-files` has both a defcustom and a function in
  ;; Emacs 31 (a Lisp-2), so here the option is
  ;; `*grep-find-ignored-files*` and the function keeps Emacs's name.

  (import
    (scheme base)
    (only (guile) cdddr cadddr caddr cddddr string-join)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core syntax-macros) prog1 dolist)
    (only (schemacs diredc) *completion-ignored-extensions*)
    (only (schemacs vc vc) *vc-directory-exclusion-list*)
    (only (schemacs files)
          *file-name-at-point-functions* wildcard-to-regexp
          file-name-extension null-device file-local-name
          make-temp-file write-region delete-file expand-file-name
          temporary-file-directory file-exists-p)
    (only (schemacs fileio) file-name-nondirectory file-directory-p
          file-name-as-directory)
    (only (schemacs buffer)
          major-mode buffer-file-name buffer-name current-buffer
          set-buffer-local-value! local-variable-p buffer-local-value
          buffer-modified-p *case-fold-search* default-directory)
    (only (schemacs symbol-props) get)
    (only (schemacs character) kbd)
    (only (schemacs keymap) make-sparse-keymap define-key set-keymap-parent)
    (only (schemacs subr) run-hook-with-args-until-success split-string
          string-replace replace-regexp-in-string delete-dups delq
          add-hook run-hooks regexp-unmatchable shell-quote-argument
          with-temp-buffer ignore-errors)
    (only (schemacs editfns)
          format point point-min point-max goto-char eobp forward-line
          line-end-position buffer-substring-no-properties insert
          insert-before-markers save-excursion ngettext propertize
          char-after point-min-marker pos-bol)
    (only (schemacs marker) copy-marker move-marker marker-position)
    (only (schemacs search) string-match string-match-p re-search-forward
          looking-at replace-match match-string match-beginning match-end
          regexp-quote)
    (only (schemacs textprop) text-property-any next-single-property-change
          get-text-property put-text-property)
    (only (schemacs fns) mapconcat mapcar concat delete %assq)
    (only (schemacs env) setenv)
    (only (schemacs simple)
          scroll-up-command scroll-down-command
          next-error-no-select previous-error-no-select)
    (only (schemacs font-lock) font-lock-mode-on?)
    (only (schemacs core derived) define-derived-mode)
    (only (schemacs progmodes compile)
          compilation-mode
          compilation-minor-mode-map compile-goto-error
          compilation-previous-file compilation-next-file
          compilation-next-error compilation-previous-error
          next-error-follow-minor-mode kill-compilation recompile
          compilation-mode-tool-bar-map
          compilation-error-face compilation-info-face
          compilation-warning-face compilation-error-regexp-alist
          set!compilation-error-regexp-alist
          set!compilation-error-screen-columns set!compilation-search-path
          set!compilation-first-column
          *compilation-filter-hook* *compilation-filter-start*
          *compilation-disable-input*
          *compilation-scroll-output* *compilation-window-height*
          *compilation-transform-file-match-alist*)
    (only (schemacs minibuffer)
          make<history> history-entries completing-read format-prompt
          completion-table-merge completion-file-name-table
          *read-file-name-completion-ignore-case*)
    (only (schemacs xdisp) file-remote-p)
    (only (schemacs process) process-file process-file-shell-command)
    (only (schemacs isearch) isearch-no-upper-case-p))

  (export
   *grep-find-ignored-directories* *grep-find-ignored-files*
   *grep-command* *grep-command-position* *grep-template*
   *grep-use-null-device* *grep-use-null-filename-separator*
   *grep-find-command* *grep-find-template* *grep-find-use-xargs*
   grep-quoting-style grep-host-defaults-alist
   *find-name-arg* grep-apply-setting grep-probe grep-hello-file
   grep-compute-defaults rgrep-find-ignored-directories
   *grep-files-aliases* grep-regexp-history grep-files-history
   *grep-read-files-function* grep-read-files--default grep-read-files
   grep--filter-list-by-dir grep-find-ignored-files
   *grep-window-height* *grep-highlight-matches* *grep-match-regexp*
   *grep-scroll-output* *grep-error-screen-columns* *grep-setup-hook*
   *grep-use-headings* *grep-search-path* grep-program find-program
   xargs-program grep-last-buffer grep-match-face grep-regexp-alist
   grep-first-column grep-error grep-hit-face grep-error-face
   grep-context-face grep-num-matches-found grep-mode-line-matches
   grep-compilation-transform-finished-rules grep-mode-map
   grep-mode-tool-bar-map grep-mode grep-process-setup grep-exit-message
   grep-filter grep--heading-filter grep-expand-template)

  (begin

    (define-custom *grep-files-aliases*
      '(("all" .   "* .*")
        ("el" .    "*.el")
        ("ch" .    "*.[ch]")
        ("c" .     "*.c")
        ("cc" .    "*.cc *.cxx *.cpp *.C *.CC *.c++")
        ("cchh" .  "*.cc *.[ch]xx *.[ch]pp *.[CHh] *.CC *.HH *.[ch]++")
        ("hh" .    "*.hxx *.hpp *.[Hh] *.HH *.h++")
        ("h" .     "*.h")
        ("l" .     "[Cc]hange[Ll]og*")
        ("am" .    "Makefile.am GNUmakefile *.mk")
        ("m" .     "[Mm]akefile*")
        ("tex" .   "*.tex")
        ("texi" .  "*.texi")
        ("asm" .   "*.[sS]"))
      "Alist of aliases for the FILES argument to `lgrep' and `rgrep'."
      :type 'alist :group 'grep)

    (define-custom *grep-find-ignored-directories*
      (*vc-directory-exclusion-list*)
      "List of names of sub-directories which `rgrep' shall not recurse into."
      :type '(choice (repeat :tag "Ignored directories" string)
                     (const :tag "No ignored directories" nil))
      :group 'grep)

    (define-custom *grep-find-ignored-files*
      (cons ".#*"
            (let loop ((rest (*completion-ignored-extensions*)) (acc '()))
              (cond ((null? rest) (reverse acc))
                    ((string-match-p "/\\'" (car rest))
                     (loop (cdr rest) acc))
                    (else
                     (loop (cdr rest) (cons (concat "*" (car rest)) acc))))))
      "List of file names which `rgrep' and `lgrep' shall exclude."
      :type '(choice (repeat :tag "Ignored file" string)
                     (const :tag "No ignored files" nil))
      :group 'grep)

    ;;------------------------------------------------------------------
    ;; Grep option defaults and `grep-compute-defaults' (`grep.el:120'-
    ;; `:235', `:699'-`:951').  These are what `xref-matches-in-directory'
    ;; needs from grep.el; the grep commands themselves remain unported.
    ;;------------------------------------------------------------------

    (define-custom *find-name-arg*
      (if (*read-file-name-completion-ignore-case*) "-iname" "-name")
      "Argument used to specify file name pattern.
If `read-file-name-completion-ignore-case' is non-nil, -iname is used so that
find also ignores case.  Otherwise, -name is used."
      :type 'string :group 'find-dired :version "22.2")
    ;; ^ A placement departure: `find-name-arg' is `find-dired.el`'s
    ;; defcustom, and find-dired.el is not ported; xref--rgrep-command is
    ;; its first reader here.

    (define grep-host-defaults-alist '())
    ;; ^ GNU Emacs's `grep-host-defaults-alist' (`grep.el:39'): "Default
    ;; values depending on target host."

    (define grep-quoting-style #f)
    ;; ^ GNU Emacs's `grep-quoting-style' (`grep.el:231'): "Whether to
    ;; use POSIX-like shell argument quoting."

    (define (grep--setting-key symbol)
      (let* ((name (symbol->string symbol))
             (n (string-length name)))
        (if (and (> n 2)
                 (char=? (string-ref name 0) #\*)
                 (char=? (string-ref name (- n 1)) #\*))
            (string->symbol (substring name 1 (- n 1)))
            symbol)))

    (define (grep--option-value symbol)
      (case (grep--setting-key symbol)
        ((grep-command) (*grep-command*))
        ((grep-template) (*grep-template*))
        ((grep-use-null-device) (*grep-use-null-device*))
        ((grep-find-command) (*grep-find-command*))
        ((grep-find-template) (*grep-find-template*))
        ((grep-use-null-filename-separator)
         (*grep-use-null-filename-separator*))
        ((grep-find-use-xargs) (*grep-find-use-xargs*))
        ((grep-highlight-matches) (*grep-highlight-matches*))
        ((grep-quoting-style) grep-quoting-style)
        (else (error "Not a grep setting: ~a" symbol))))

    (define (grep--option-set! symbol value)
      (case (grep--setting-key symbol)
        ((grep-command) (*grep-command* value))
        ((grep-template) (*grep-template* value))
        ((grep-use-null-device) (*grep-use-null-device* value))
        ((grep-find-command) (*grep-find-command* value))
        ((grep-find-template) (*grep-find-template* value))
        ((grep-use-null-filename-separator)
         (*grep-use-null-filename-separator* value))
        ((grep-find-use-xargs) (*grep-find-use-xargs* value))
        ((grep-highlight-matches) (*grep-highlight-matches* value))
        ((grep-quoting-style) (set! grep-quoting-style value))
        (else (error "Not a grep setting: ~a" symbol)))
      value)

    (define (grep-apply-setting symbol value)
      "Set SYMBOL to VALUE, and update `grep-host-defaults-alist'.
SYMBOL should be one of `grep-command', `grep-template',
`grep-use-null-device', `grep-find-command', `grep-find-template',
`grep-find-use-xargs', `grep-use-null-filename-separator',
`grep-highlight-matches', or `grep-quoting-style'."
      (when (pair? grep-host-defaults-alist)
        (let* ((key (grep--setting-key symbol))
               (host-id
                (string->symbol (or (file-remote-p (default-directory))
                                    "localhost")))
               (host-defaults (%assq host-id grep-host-defaults-alist))
               (defaults (%assq #f grep-host-defaults-alist)))
          (when (pair? host-defaults)
            (let ((cell (%assq key (cdr host-defaults))))
              (when (pair? cell) (set-car! (cdr cell) value))))
          (when (pair? defaults)
            (let ((cell (%assq key (cdr defaults))))
              (when (pair? cell) (set-car! (cdr cell) value))))))
      (grep--option-set! symbol value)
      value)

    (define-custom *grep-command* #f
      "The default grep command for \\[grep].
If the grep program used supports an option to always include file names
in its output (such as the `-H' option to GNU grep), it's a good idea to
include it when specifying `grep-command'.

In interactive usage, the actual value of this variable is set up
by `grep-compute-defaults'; to change the default value, use
\\[customize] or call the function `grep-apply-setting'.

Also see `grep-command-position'."
      :type '(choice string (const :tag "Not Set" nil))
      :set grep-apply-setting)

    (define-custom *grep-command-position* #f
      "Where to put point when prompting for a grep command.
This controls the placement of point in the minibuffer when Emacs
prompts for the grep command.  If nil, put point at the end of
the suggested command.  If non-nil, this should be the one-based
position in the minibuffer where to place point."
      :type '(choice (const :tag "At the end" nil) natnum))

    (define-custom *grep-template* #f
      "The default command to run for \\[lgrep].
The following place holders should be present in the string:
 <C> - place to put the options like -i and --color.
 <F> - file names and wildcards to search.
 <X> - file names and wildcards to exclude.
 <R> - the regular expression searched for.
 <N> - place to insert `null-device'.

In interactive usage, the actual value of this variable is set up
by `grep-compute-defaults'; to change the default value, use
\\[customize] or call the function `grep-apply-setting'."
      :type '(choice string (const :tag "Not Set" nil))
      :set grep-apply-setting :version "22.1")

    (define-custom *grep-use-null-device* 'auto-detect
      "If t, append the value of `null-device' to `grep' commands.
This is done to ensure that the output of grep includes the filename of
any match in the case where only a single file is searched, and is not
necessary if the grep program used supports the `-H' option.

In interactive usage, the actual value of this variable is set up
by `grep-compute-defaults'; to change the default value, use
\\[customize] or call the function `grep-apply-setting'."
      :type '(choice (const :tag "Do Not Append Null Device" nil)
                     (const :tag "Append Null Device" t)
                     (other :tag "Not Set" auto-detect))
      :set grep-apply-setting)

    (define-custom *grep-use-null-filename-separator* 'auto-detect
      "If non-nil, use `grep's `--null' option.
This is done to disambiguate file names in `grep's output."
      :version "26.1"
      :type '(choice (const :tag "Do Not Use `--null'" nil)
                     (const :tag "Use `--null'" t)
                     (other :tag "Not Set" auto-detect))
      :set grep-apply-setting)

    (define-custom *grep-find-command* #f
      "The default find command for \\[grep-find].
In interactive usage, the actual value of this variable is set up
by `grep-compute-defaults'; to change the default value, use
\\[customize] or call the function `grep-apply-setting'.

This variable can either be a string, or a cons of the
form (COMMAND . POSITION).  In the latter case, COMMAND will be
used as the default command, and point will be placed at POSITION
for easier editing."
      :type '(choice string (cons string integer)
                     (const :tag "Not Set" nil))
      :set grep-apply-setting)

    (define-custom *grep-find-template* #f
      "The default command to run for \\[rgrep].
The following place holders should be present in the string:
 <D> - base directory for find
 <X> - find options to restrict or expand the directory list
 <F> - find options to limit the files matched
 <C> - place to put the grep options like -i and --color
 <R> - the regular expression searched for.
In interactive usage, the actual value of this variable is set up
by `grep-compute-defaults'; to change the default value, use
\\[customize] or call the function `grep-apply-setting'."
      :type '(choice string (const :tag "Not Set" nil))
      :set grep-apply-setting :version "22.1")

    (define-custom *grep-find-use-xargs* #f
      "How to invoke find and grep.
If `exec', use `find -exec {} ;'.
If `exec-plus' use `find -exec {} +'.
If `gnu', use `find -print0' and `xargs -0'.
If `gnu-sort', use `find -print0', `sort -z' and `xargs -0'.
Any other value means to use `find -print' and `xargs'.

This variable's value takes effect when `grep-compute-defaults' is called."
      :type '(choice (const :tag "find -exec {} ;" exec)
                     (const :tag "find -exec {} +" exec-plus)
                     (const :tag "find -print0 | xargs -0" gnu)
                     (const :tag "find -print0 | sort -z | xargs -0'" gnu-sort)
                     string
                     (const :tag "Not Set" nil))
      :set grep-apply-setting :version "27.1")

    (define (rgrep-find-ignored-directories dir)
      "Return the list of ignored directories applicable to DIR."
      (grep--filter-list-by-dir (*grep-find-ignored-directories*) dir))

    (define grep-regexp-history (make<history> '()))
    (define grep-files-history (make<history> '()))

    (define (grep--filter-list-by-dir list dir)
      "Include elements of LIST which are applicable to DIR."
      (let loop ((rest list) (acc '()))
        (cond ((null? rest) (reverse acc))
              (else
               (let ((ignore (car rest)))
                 (cond ((string? ignore)
                        (loop (cdr rest) (cons ignore acc)))
                       ((pair? ignore)
                        (if ((car ignore) dir)
                            (loop (cdr rest) (cons (cdr ignore) acc))
                            (loop (cdr rest) acc)))
                       (else (loop (cdr rest) acc))))))))

    (define (grep-find-ignored-files dir)
      "Return the list of ignored files applicable to DIR."
      (grep--filter-list-by-dir (*grep-find-ignored-files*) dir))

    (define (grep-read-files--default)
      ;; GNU Emacs's `grep-read-files--default' (`grep.el:1258`).
      (let ((old-function (get major-mode grep-read-files)))
        (if old-function
            (old-function)
            (let ((file-name-at-point
                   (run-hook-with-args-until-success
                    *file-name-at-point-functions*)))
              (or (if (and (string? file-name-at-point)
                           (not (file-directory-p file-name-at-point)))
                      file-name-at-point
                      #f)
                  (buffer-file-name)
                  (replace-regexp-in-string
                   "<[0-9]+>\\'" "" (buffer-name)))))))

    (define *grep-read-files-function* (make-parameter #f))
    ;; ^ GNU Emacs's `grep-read-files-function'; default installed after
    ;; `grep-read-files--default` exists.

    (define (grep-read-files regexp)
      "Read a file-name pattern arg for interactive grep.
The pattern can include shell wildcards.  As SPC can trigger
completion when entering a pattern, including it requires
quoting, e.g. `\\\\[quoted-insert]<space>'.

REGEXP is used as a string in the prompt."
      (let* ((bn ((or (*grep-read-files-function*) grep-read-files--default)))
             (fn (and bn (string? bn) (file-name-nondirectory bn)))
             (default-alias
              (and fn
                   (let ((aliases (let loop ((as (*grep-files-aliases*)) (acc '()))
                                    (cond ((null? as) (reverse acc))
                                          ((equal? (car (car as)) "all")
                                           (loop (cdr as) acc))
                                          (else (loop (cdr as)
                                                      (cons (car as) acc)))))))
                     (let loop ((rest aliases))
                       (cond
                        ((null? rest) #f)
                        ((string-match
                          (mapconcat wildcard-to-regexp
                                     (split-string (cdr (car rest)) #f #t)
                                     "\\|")
                          fn)
                         (cdr (car rest)))
                        (else (loop (cdr rest))))))))
             (default-extension
              (and fn
                   (let ((ext (file-name-extension fn)))
                     (and ext (concat "*." ext)))))
             (default
              (or default-alias
                  default-extension
                  (let ((he (history-entries grep-files-history)))
                    (and (pair? he) (car he)))
                  (car (car (*grep-files-aliases*)))))
             (defaults
              (delete-dups
               (delq #f
                     (append (list default default-alias default-extension)
                             (mapcar (lambda (a) (car a)) (*grep-files-aliases*))))))
             (files (completing-read
                     (format-prompt "Search for \"%s\" in files matching wildcard"
                                    default regexp)
                     (completion-table-merge defaults completion-file-name-table)
                     #f #f #f grep-files-history defaults)))
        (and files
             (or (let ((cell (assoc files (*grep-files-aliases*))))
                   (and cell (cdr cell)))
                 files))))

    (*grep-read-files-function* grep-read-files--default)

    ;;------------------------------------------------------------------
    ;; Grep mode and the compilation integration (`grep.el:299'-`:1036').
    ;;------------------------------------------------------------------
    ;;
    ;; Ported here so Eshell's `grep' (`em-unix.scm') gets the real
    ;; `grep-mode` and the `*grep*` buffer, as Emacs's `eshell-grep`
    ;; passes `#'grep-mode` to `eshell-compile`.  The grep commands
    ;; (`grep`, `lgrep`, `rgrep`, `grep-find`, `zrgrep`) and
    ;; `grep-compute-defaults` remain unported; see the header.

    (defgroup grep ()
      "Run `grep' and display the results."
      :group 'tools :group 'processes)

    (define-custom *grep-window-height* #f
      "Number of lines in a grep window.  If nil, use `compilation-window-height'."
      :type '(choice (const :tag "Default" nil) integer)
      :version "22.1" :group 'grep)

    (define-custom *grep-highlight-matches* 'auto-detect
      "Use special markers to highlight grep matches."
      :type '(choice (const :tag "Do not highlight matches with grep markers" nil)
                     (const :tag "Highlight matches with grep markers" t)
                     (const :tag "Use --color=always" always)
                     (const :tag "Use --color=auto" auto)
                     (other :tag "Not Set" auto-detect))
      :version "22.1" :group 'grep)

    (define-custom *grep-match-regexp*
      "\x1b\\[\\(?:0?1;\\)?31m\\(.*?\\)\x1b\\[[0-9]*m"
      "Regular expression matching grep markers to highlight."
      :type 'regexp :version "28.1" :group 'grep)

    (define-custom *grep-scroll-output* #f
      "Non-nil to scroll the *grep* buffer window as output appears."
      :type 'boolean :version "22.1" :group 'grep)

    (define-custom *grep-error-screen-columns* #f
      "If non-nil, column numbers in grep hits are screen columns.
See `compilation-error-screen-columns'."
      :type '(choice (const :tag "Default" nil) integer)
      :version "22.1" :group 'grep)

    (define-custom *grep-setup-hook* '()
      "List of hook functions run by `grep-process-setup' (see `run-hooks')."
      :type 'hook :group 'grep)

    (define-custom *grep-search-path* '(#f)
      "List of directories to search for files named in grep messages."
      :version "27.1"
      :type '(repeat (choice (const :tag "Default" nil) string))
      :group 'grep)

    (define-custom *grep-use-headings* #f
      "If non-nil, subdivide grep output into sections, one per file."
      :type 'boolean :version "30.1" :group 'grep)

    (define grep-mode-map (make-sparse-keymap))
    (set-keymap-parent grep-mode-map compilation-minor-mode-map)
    (define-key grep-mode-map (kbd "SPC") scroll-up-command)
    (define-key grep-mode-map (kbd "S-SPC") scroll-down-command)
    (define-key grep-mode-map (kbd "DEL") scroll-down-command)
    (define-key grep-mode-map (kbd "C-c C-f") next-error-follow-minor-mode)
    (define-key grep-mode-map (kbd "RET") compile-goto-error)
    (define-key grep-mode-map (kbd "{") compilation-previous-file)
    (define-key grep-mode-map (kbd "}") compilation-next-file)
    (define-key grep-mode-map (kbd "TAB") compilation-next-error)
    (define-key grep-mode-map (kbd "<backtab>") compilation-previous-error)

    ;; Emacs builds this from the global tool bar with its own additions;
    ;; the compilation bar already carries the same four buttons and the
    ;; same separator, so it stands in until grep's own copy is ported.
    (define grep-mode-tool-bar-map compilation-mode-tool-bar-map)

    (define grep-last-buffer #f)

    (define grep-match-face 'match)

    (define %grep--nul (string (integer->char 0)))
    (define %grep--nl (string #\newline))

    (define grep-regexp-alist
      (list
       (list
        (string-append
         "^\\(?:"
         ;; Parse using NUL characters when `--null' is used.
         "\\(?1:[^" %grep--nul %grep--nl "]+\\)\\(?3:" %grep--nul
         "\\)\\(?2:[0-9]+\\):"
         "\\|"
         ;; Fallback if `--null' is not used.
         "\\(?1:"
         "\\(?:[a-zA-Z]:\\)?"
         "[^" %grep--nl ":]+?[^" %grep--nl "/:]\\):[\t ]*\\(?2:[1-9][0-9]*\\)[\t ]*:"
         "\\)")
        1 2
        ;; Calculate column positions (col . end-col) of first grep match.
        (cons
         (lambda ()
           (when (*grep-highlight-matches*)
             (let* ((beg (match-end 0))
                    (end (save-excursion (goto-char beg)
                                         (line-end-position)))
                    (mbeg (text-property-any
                           beg end 'font-lock-face grep-match-face)))
               (when mbeg (- mbeg beg)))))
         (lambda ()
           (when (*grep-highlight-matches*)
             (let* ((beg (match-end 0))
                    (end (save-excursion (goto-char beg)
                                         (line-end-position)))
                    (mbeg (text-property-any
                           beg end 'font-lock-face grep-match-face))
                    (mend (and mbeg (next-single-property-change
                                     mbeg 'font-lock-face #f end))))
               (when mend (- mend beg 1))))))
        #f #f
        (list 3 (list 'quote (list 'face #f 'display ":"))))
       (list "^Binary file \\(.+\\) matches" 1 #f #f 0 1)))

    (define grep-first-column 0)
    (define grep-error "grep hit")
    (define grep-hit-face compilation-info-face)
    (define grep-error-face 'compilation-error)
    (define grep-context-face 'shadow)
    (define grep-num-matches-found 0)

    (define (grep--num-matches-found)
      (let ((b (current-buffer)))
        (if (and b (local-variable-p 'grep-num-matches-found b))
            (buffer-local-value b 'grep-num-matches-found 0)
            grep-num-matches-found)))
    (define (grep--set-num-matches-found! value)
      (set-buffer-local-value! (current-buffer)
                               'grep-num-matches-found value))

    (define grep-mode-line-matches
      (list " ["
            (list ':propertize
                  (list ':eval
                        (lambda ()
                          (number->string (grep--num-matches-found))))
                  'face grep-hit-face
                  'help-echo "Number of matches so far")
            "]"))

    (define grep-compilation-transform-finished-rules
      '(("^Grep[/a-zA-Z]* finished with \\(?:\\(\\(?:[0-9]+ \\)?match\\(?:es\\)? found\\)\\|\\(no matches found\\)\\).*" . #f)
        ("^Grep[/a-zA-Z]* \\(exited abnormally\\|interrupt\\|killed\\|terminated\\)\\(?:.*with code \\([0-9]+\\)\\)?.*" . #f)))

    (define grep-program "grep")
    (define find-program "find")
    (define xargs-program "xargs")

    (define-custom *grep-find-abbreviate* #t
      "If non-nil, hide part of rgrep/lgrep/zrgrep command line."
      :type 'boolean :version "27.1" :group 'grep)

    (define (grep-process-setup)
      "Setup compilation variables and buffer for `grep'."
      (when (eq? (*grep-highlight-matches*) 'auto-detect)
        (grep-compute-defaults))
      (unless (or (eq? (*grep-highlight-matches*) 'auto-detect)
                  (not (*grep-highlight-matches*))
                  (not (font-lock-mode-on?)))
        (setenv "TERM" "emacs-grep")
        (setenv "GREP_COLOR" "01;31")
        (setenv "GREP_COLORS" "mt=01;31:fn=:ln=:bn=:se=:sl=:cx=:ne"))
      (grep--set-num-matches-found! 0)
      (set-buffer-local-value! (current-buffer)
                               'compilation-exit-message-function
                               grep-exit-message)
      (run-hooks *grep-setup-hook*))

    (define (grep-exit-message status code msg)
      "Return a status message for grep results."
      (if (eq? status 'exit)
          (cond ((and (zero? code) (buffer-modified-p))
                 (let ((n (grep--num-matches-found)))
                   (if (> n 0)
                       (cons (format (ngettext "finished with %d match found\n"
                                               "finished with %d matches found\n"
                                               n)
                                     n)
                             "matched")
                       (cons "finished with matches found\n" "matched"))))
                ((not (buffer-modified-p))
                 (cons "finished with no matches found\n" "no match"))
                (else (cons msg code)))
          (cons msg code)))

    (define (grep-filter)
      "Handle match highlighting escape sequences inserted by the grep process.
This function is called from `compilation-filter-hook'."
      (save-excursion
        (forward-line 0)
        (let ((end (point)) (beg #f))
          (goto-char (*compilation-filter-start*))
          (forward-line 0)
          (set! beg (point))
          ;; Only operate on whole lines so we don't get caught with part
          ;; of an escape sequence in one chunk and the rest in another.
          (when (< (point) end)
            (set! end (copy-marker end))
            ;; Highlight grep matches and delete marking sequences.
            (let loop ()
              (when (re-search-forward *grep-match-regexp* end 1)
                (replace-match (propertize (match-string 1)
                                           'face #f
                                           'font-lock-face grep-match-face)
                               #t #t)
                (grep--set-num-matches-found!
                 (+ (grep--num-matches-found) 1))
                (loop)))
            ;; Delete all remaining escape sequences
            (goto-char beg)
            (let loop ()
              (when (re-search-forward "\x1b\\[[0-9;]*[mK]" end 1)
                (replace-match "" #t #t)
                (loop)))))))

    (define (grep--heading-filter)
      "Filter function to add headings to output of a grep process."
      ;; `grep-use-headings` is off by default; the headings filter's
      ;; outline integration is not carried (no `outline-search-function`).
      (let ((state (let ((b (current-buffer)))
                     (and b (buffer-local-value b 'grep--heading-state #f)))))
        (unless state
          (set! state (cons (point-min-marker) #f))
          (set-buffer-local-value! (current-buffer) 'grep--heading-state state))
        (save-excursion
          (let ((limit (car state)))
            (move-marker limit (prog1 (pos-bol) (goto-char limit)))
            (let loop ()
              (when (re-search-forward grep-heading-regexp limit #t)
                (unless (get-text-property (point) 'compilation-annotation)
                  (let ((heading (match-string 1))
                        (start (match-beginning 2))
                        (end (match-end 2)))
                    (when start
                      (put-text-property start end 'invisible #t))
                    (when (and heading (not (equal? heading (cdr state))))
                      (save-excursion
                        (goto-char (pos-bol))
                        (insert-before-markers
                         (format "%s\n" heading)))
                      (set-cdr! state heading))))
                (loop)))))))

    (define grep-heading-regexp
      (string-append
       "^\\(?:"
       "\\(?:"
       "\\(?2:\\(?1:[^" %grep--nul "#\n]+\\)" %grep--nul "\\)"
       "\\|"
       "\\(?2:\\(?1:[^" %grep--nl "]+?\\)[:=-]\\)"
       "\\)"
       "[0-9]+[:=-]"))

    (define-custom grep-mode-hook '()
      "Hook run when entering Grep mode."
      :type 'hook :group 'grep)

    (define-derived-mode (grep-mode compilation-mode "Grep"
                                   grep-mode-map grep-mode-hook)
      "Sets `grep-last-buffer' and `compilation-window-height'."
      (set! grep-last-buffer (current-buffer))
      (set-buffer-local-value! (current-buffer) 'tool-bar-map
                               grep-mode-tool-bar-map)
      (set-buffer-local-value! (current-buffer) 'compilation-error-face
                               grep-hit-face)
      (set!compilation-error-regexp-alist grep-regexp-alist)
      (set-buffer-local-value!
       (current-buffer) 'compilation-transform-file-match-alist
       (append grep-compilation-transform-finished-rules
               (*compilation-transform-file-match-alist*)))
      (set-buffer-local-value! (current-buffer)
                               'compilation-mode-line-errors
                               grep-mode-line-matches)
      ;; compilation-directory-matcher can't be nil, so we set it to a
      ;; regexp that can never match.
      (set-buffer-local-value! (current-buffer)
                               'compilation-directory-matcher
                               (list regexp-unmatchable))
      (set-buffer-local-value! (current-buffer)
                               'compilation-process-setup-function
                               grep-process-setup)
      (set-buffer-local-value! (current-buffer)
                               'compilation-disable-input #t)
      (set!compilation-error-screen-columns (*grep-error-screen-columns*))
      ;; The alias half of `define-compilation-mode` (`compile.el:2555'):
      ;; `grep-XXX' options copied to their `compilation-XXX' variables.
      (set-buffer-local-value! (current-buffer) 'compilation-window-height
                               (*grep-window-height*))
      (set-buffer-local-value! (current-buffer) 'compilation-scroll-output
                               (*grep-scroll-output*))
      (set-buffer-local-value! (current-buffer) 'compilation-error
                               grep-error)
      (set!compilation-first-column grep-first-column)
      (set!compilation-search-path (*grep-search-path*))
      (when (*grep-use-headings*)
        (add-hook *compilation-filter-hook* grep--heading-filter 80 #t))
      (add-hook *compilation-filter-hook* grep-filter #f #t))

    ;;----------------------------------------------------------------
    ;; `grep-expand-template' - `grep.el:1227'
    ;;----------------------------------------------------------------

    (define (grep-probe command args . rest)
      ;; GNU Emacs's `grep-probe' (`grep.el:699').
      ;;--------------------------------------------------------------
      (let ((func (if (pair? rest) (car rest) #f))
            (result (if (and (pair? rest) (pair? (cdr rest)))
                        (cadr rest)
                        0)))
        (equal? (guard (e (#t #f))
                  (apply (or func process-file) command args))
                (or result 0))))

    (define %grep-hello-file-cache #f)

    (define (grep-hello-file)
      ;; GNU Emacs's `grep-hello-file' (`grep.el:706').  Emacs's local arm
      ;; uses `HELLO' in `data-directory'; this tree has no `data-directory'
      ;; or HELLO file, so the local arm creates a temporary file with the
      ;; same "Copyright" line (a named departure in DEPARTURES.md).
      ;;--------------------------------------------------------------
      (cond ((file-remote-p (default-directory))
             (let ((file-name (make-temp-file
                               (file-name-as-directory
                                (temporary-file-directory)))))
               (when (file-remote-p file-name)
                 (with-temp-buffer
                   (write-region "Copyright\n" #f file-name)))
               file-name))
            (else
             (unless (and %grep-hello-file-cache
                          (file-exists-p %grep-hello-file-cache))
               (set! %grep-hello-file-cache
                     (make-temp-file "grep-hello")))
             (with-temp-buffer
               (write-region "Copyright\n" #f %grep-hello-file-cache))
             %grep-hello-file-cache)))

    (define (grep-compute-defaults)
      "Compute the defaults for the `grep' command.
The value depends on `grep-command', `grep-template',
`grep-use-null-device', `grep-find-command', `grep-find-template',
`grep-use-null-filename-separator', `grep-find-use-xargs',
`grep-highlight-matches', and `grep-quoting-style'."
      ;; GNU Emacs's `grep-compute-defaults' (`grep.el:730').
      ;;--------------------------------------------------------------
      (unless (pair? grep-host-defaults-alist)
        (set! grep-host-defaults-alist
              (cons (cons #f
                          (list (list 'grep-command (*grep-command*))
                                (list 'grep-template (*grep-template*))
                                (list 'grep-use-null-device
                                      (*grep-use-null-device*))
                                (list 'grep-find-command
                                      (*grep-find-command*))
                                (list 'grep-find-template
                                      (*grep-find-template*))
                                (list 'grep-use-null-filename-separator
                                      (*grep-use-null-filename-separator*))
                                (list 'grep-find-use-xargs
                                      (*grep-find-use-xargs*))
                                (list 'grep-highlight-matches
                                      (*grep-highlight-matches*))
                                (list 'grep-quoting-style
                                      grep-quoting-style)))
                    '())))
      (let* ((remote (file-remote-p (default-directory)))
             (host-id (string->symbol (or remote "localhost")))
             (host-defaults (%assq host-id grep-host-defaults-alist))
             (defaults (%assq #f grep-host-defaults-alist))
             (quot-braces (shell-quote-argument "{}"))
             (quot-scolon (shell-quote-argument ";"))
             (quot-xargs-program xargs-program))
        (dolist (setting '(grep-command grep-template
                           grep-use-null-device grep-find-command
                           grep-use-null-filename-separator
                           grep-find-template grep-find-use-xargs
                           grep-highlight-matches))
          (grep--option-set!
           setting
           (cadr (or (%assq setting host-defaults)
                     (%assq setting defaults)))))
        ;; The Solaris /usr/bin/grep arm is not carried: this tree has no
        ;; `system-configuration' and runs on GNU/Linux.
        (unless (or (not (*grep-use-null-device*))
                    (eq? (*grep-use-null-device*) #t))
          (*grep-use-null-device*
           (with-temp-buffer
             (let ((hello-file (grep-hello-file)))
               (prog1
                   (not
                    (and (if (*grep-command*)
                             (grep-probe
                              (*grep-command*)
                              (list #f #t #f "^Copyright"
                                    (file-local-name hello-file))
                              process-file-shell-command)
                             (grep-probe
                              grep-program
                              (list #f #t #f "-nH" "^Copyright"
                                    (file-local-name hello-file))))
                         (begin
                           (goto-char (point-min))
                           (looking-at
                            (concat (regexp-quote (file-local-name hello-file))
                                    ":[0-9]+:Copyright")))))
                 (when (file-remote-p hello-file)
                   (delete-file hello-file)))))))
        (when (eq? (*grep-use-null-filename-separator*) 'auto-detect)
          (*grep-use-null-filename-separator*
           (with-temp-buffer
             (let ((hello-file (grep-hello-file)))
               (prog1
                   (let ((args (list "--null" "-ne" "^Copyright"
                                     (file-local-name hello-file))))
                     (if (*grep-use-null-device*)
                         (set! args (append args (list null-device)))
                         (set! args (cons "-H" args)))
                     (and (grep-probe grep-program
                                      (cons #f (cons #t (cons #f args))))
                          (begin
                            (goto-char (point-min))
                            (looking-at
                             (concat (regexp-quote (file-local-name hello-file))
                                     "\0[0-9]+:Copyright")))))
                 (when (file-remote-p hello-file)
                   (delete-file hello-file)))))))
        (when (eq? (*grep-highlight-matches*) 'auto-detect)
          (*grep-highlight-matches*
           (with-temp-buffer
             (grep-probe grep-program (list #f #t #f "--help"))
             (goto-char (point-min))
             (and (let ((*case-fold-search* #f))
                    (re-search-forward "--color[^a-z]" #f #t))
                  'auto))))
        (unless (and (*grep-command*) (*grep-find-command*)
                     (*grep-template*) (*grep-find-template*))
          (let ((grep-options
                 (string-append
                  (if (*grep-use-null-device*) "-n" "-nH")
                  (if (*grep-use-null-filename-separator*) " --null" "")
                  (if (grep-probe grep-program
                                  (list #f #f #f "-e" "foo" null-device)
                                  #f 1)
                      " -e"
                      ""))))
            (unless (*grep-command*)
              (*grep-command*
               (format "%s %s %s "
                         grep-program
                         (or (and (*grep-highlight-matches*)
                                  (grep-probe
                                   grep-program
                                   (list #f #f #f "--color" "x" null-device)
                                   #f 1)
                                  (if (eq? (*grep-highlight-matches*) 'always)
                                      "--color=always" "--color=auto"))
                             "")
                         grep-options)))
            (unless (*grep-template*)
              (*grep-template*
               (format "%s <X> <C> %s <R> <F>"
                         grep-program grep-options)))
            (unless (*grep-find-use-xargs*)
              (*grep-find-use-xargs*
               (cond
                ((and (grep-probe find-program
                                   (list #f #f #f null-device "-print0"))
                      (grep-probe xargs-program
                                  (list #f #f #f "-0" "echo")))
                 'gnu)
                ((grep-probe find-program
                             (list #f #f #f null-device "-exec" "echo"
                                   "{}" "+"))
                 'exec-plus)
                (else 'exec))))
            (unless (*grep-find-command*)
              (*grep-find-command*
               (cond
                ((eq? (*grep-find-use-xargs*) 'gnu)
                 (format "%s . -type f -print0 | %s -0 %s"
                           find-program quot-xargs-program (*grep-command*)))
                ((eq? (*grep-find-use-xargs*) 'gnu-sort)
                 (format "%s . -type f -print0 | sort -z | %s -0 %s"
                           find-program quot-xargs-program (*grep-command*)))
                ((memq (*grep-find-use-xargs*) '(exec exec-plus))
                 (let ((cmd0 (format "%s . -type f -exec %s"
                                       find-program (*grep-command*)))
                       (null (if (*grep-use-null-device*)
                                 (format "%s " null-device)
                                 "")))
                   (cons
                    (if (eq? (*grep-find-use-xargs*) 'exec-plus)
                        (format "%s %s%s +" cmd0 null quot-braces)
                        (format "%s %s %s%s"
                                  cmd0 quot-braces null quot-scolon))
                    (+ 1 (string-length cmd0)))))
                (else
                 (format "%s . -type f -print | %s %s"
                           find-program quot-xargs-program
                           (*grep-command*))))))
            (unless (*grep-find-template*)
              (*grep-find-template*
               (let ((gcmd (format "%s <C> %s <R>"
                                     grep-program grep-options))
                     (null (if (*grep-use-null-device*)
                               (format "%s " null-device)
                               "")))
                 (cond
                  ((eq? (*grep-find-use-xargs*) 'gnu)
                   (format "%s -H <D> <X> -type f <F> -print0 | %s -0 %s"
                             find-program quot-xargs-program gcmd))
                  ((eq? (*grep-find-use-xargs*) 'gnu-sort)
                   (format "%s -H <D> <X> -type f <F> -print0 | sort -z | %s -0 %s"
                             find-program quot-xargs-program gcmd))
                  ((eq? (*grep-find-use-xargs*) 'exec)
                   (format "%s -H <D> <X> -type f <F> -exec %s %s %s%s"
                             find-program gcmd quot-braces null quot-scolon))
                  ((eq? (*grep-find-use-xargs*) 'exec-plus)
                   (format "%s -H <D> <X> -type f <F> -exec %s %s%s +"
                             find-program gcmd null quot-braces))
                  (else
                   (format "%s -H <D> <X> -type f <F> -print | %s %s"
                             find-program quot-xargs-program gcmd))))))
            (set! grep-quoting-style (and remote 'posix))))
        (set! grep-host-defaults-alist
              (delete (%assq host-id grep-host-defaults-alist)
                      grep-host-defaults-alist))
        (set! grep-host-defaults-alist
              (cons (cons host-id
                          (list (list 'grep-command (*grep-command*))
                                (list 'grep-template (*grep-template*))
                                (list 'grep-use-null-device
                                      (*grep-use-null-device*))
                                (list 'grep-find-command
                                      (*grep-find-command*))
                                (list 'grep-find-template
                                      (*grep-find-template*))
                                (list 'grep-use-null-filename-separator
                                      (*grep-use-null-filename-separator*))
                                (list 'grep-find-use-xargs
                                      (*grep-find-use-xargs*))
                                (list 'grep-highlight-matches
                                      (*grep-highlight-matches*))
                                (list 'grep-quoting-style
                                      grep-quoting-style)))
                    grep-host-defaults-alist))))

    (define (grep-expand-template template . args)
      "Expand grep COMMAND string replacing <C>, <D>, <F>, <R>, and <X>."
      (let* ((regexp (if (pair? args) (car args) #f))
             (files (if (and (pair? args) (pair? (cdr args))) (cadr args) #f))
             (dir (if (and (pair? args) (pair? (cdr args)) (pair? (cddr args)))
                      (caddr args) #f))
             (excl (if (and (pair? args) (pair? (cdr args)) (pair? (cddr args))
                            (pair? (cdddr args)))
                       (cadddr args) #f))
             (more-opts (if (and (pair? args) (pair? (cdr args))
                                 (pair? (cddr args)) (pair? (cdddr args))
                                 (pair? (cddddr args)))
                            (car (cddddr args)) #f))
             (opts
              (let ((opts (or more-opts '())))
                (when (and (*case-fold-search*) (isearch-no-upper-case-p regexp #t))
                  (set! opts (cons "-i" opts)))
                (cond
                 ((eq? (*grep-highlight-matches*) 'always)
                  (set! opts (cons "--color=always" opts)))
                 ((eq? (*grep-highlight-matches*) 'auto)
                  (set! opts (cons "--color=auto" opts))))
                opts))
             (subst
              (lambda (key replacement)
                (set! template (string-replace key replacement template)))))
        (subst "<C>" (string-join (map (lambda (x) (if (string? x) x (format "%s" x))) opts) " "))
        (subst "<D>" (if dir dir "."))
        (subst "<F>" (if files files ""))
        (subst "<N>" null-device)
        (subst "<X>" (if excl excl ""))
        (subst "<R>" (shell-quote-argument (if regexp regexp "") grep-quoting-style))
        template))

    ))
