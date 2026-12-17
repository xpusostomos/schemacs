(define-library (schemacs progmodes grep)
  ;; A partial port of GNU Emacs's `lisp/progmodes/grep.el'.
  ;;
  ;; Ported: the ignore options and histories, `grep-files-aliases`,
  ;; `grep--filter-list-by-dir`, `grep-find-ignored-files`,
  ;; `grep-read-files--default`, `grep-read-files`; and the grep mode
  ;; and compilation integration - `grep-mode`, `grep-mode-map`,
  ;; `grep-process-setup`, `grep-exit-message`, `grep-filter`,
  ;; `grep--heading-filter`, the grep faces/variables and the regexp
  ;; table - so Eshell's `grep` opens a real `*grep*` buffer.
  ;;
  ;; **Not ported**: the grep commands (`grep`, `lgrep`, `rgrep`,
  ;; `grep-find`, `zrgrep`), `grep-compute-defaults` and the
  ;; `grep-command`/`grep-template` defaults, `grep-edit-mode`,
  ;; `grep-mode-tool-bar-map` (the compilation bar stands in),
  ;; `grep-mode-font-lock-keywords` (the compilation keywords stand in),
  ;; `grep-find-abbreviate-properties`/`grep-find-toggle-abbreviation`
  ;; and the `outline-search-function` integration of headings.
  ;; `grep-highlight-matches`'s default is `auto` (the value the
  ;; unported `grep-compute-defaults` computes here) rather than
  ;; `auto-detect`.  `project-find-regexp` only calls `grep-read-files`;
  ;; it is reached through the seam in `project.scm` until xref.el lands.
  ;;
  ;; **Representation departures**: the two history variables are
  ;; `<history>` records rather than lists, as every history is here;
  ;; `grep-find-ignored-files` has both a defcustom and a function in
  ;; Emacs 31 (a Lisp-2), so here the option is
  ;; `*grep-find-ignored-files*` and the function keeps Emacs's name.

  (import
    (scheme base)
    (only (guile) cdddr cadddr)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core syntax-macros) prog1)
    (only (schemacs diredc) *completion-ignored-extensions*)
    (only (schemacs vc vc) *vc-directory-exclusion-list*)
    (only (schemacs files)
          *file-name-at-point-functions* wildcard-to-regexp
          file-name-extension)
    (only (schemacs fileio) file-name-nondirectory file-directory-p)
    (only (schemacs buffer)
          major-mode buffer-file-name buffer-name current-buffer
          set-buffer-local-value! local-variable-p buffer-local-value
          buffer-modified-p)
    (only (schemacs symbol-props) get)
    (only (schemacs character) kbd)
    (only (schemacs keymap) make-sparse-keymap define-key set-keymap-parent)
    (only (schemacs subr) run-hook-with-args-until-success split-string
          string-replace replace-regexp-in-string delete-dups delq
          add-hook run-hooks regexp-unmatchable)
    (only (schemacs editfns)
          format point point-min point-max goto-char eobp forward-line
          line-end-position buffer-substring-no-properties insert
          insert-before-markers save-excursion ngettext propertize
          char-after point-min-marker pos-bol)
    (only (schemacs marker) copy-marker move-marker marker-position)
    (only (schemacs search) string-match string-match-p re-search-forward
          looking-at replace-match match-string match-beginning match-end)
    (only (schemacs textprop) text-property-any next-single-property-change
          get-text-property put-text-property)
    (only (schemacs fns) mapconcat mapcar concat)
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
          completion-table-merge completion-file-name-table))

  (export
   *grep-find-ignored-directories* *grep-find-ignored-files*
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
   grep-filter grep--heading-filter)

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

    (define-custom *grep-highlight-matches* 'auto
      ;; GNU Emacs's default is `auto-detect', which `grep-process-setup'
      ;; resolves through `grep-compute-defaults'.  That function waits on
      ;; the unported grep commands; on this system its probe settles on
      ;; `auto', which is the value used here (a departure in DEPARTURES.md).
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
    (define xargs-program "xargs")

    (define-custom *grep-find-abbreviate* #t
      "If non-nil, hide part of rgrep/lgrep/zrgrep command line."
      :type 'boolean :version "27.1" :group 'grep)

    (define (grep-process-setup)
      "Setup compilation variables and buffer for `grep'."
      (when (eq? (*grep-highlight-matches*) 'auto-detect)
        ;; `grep-compute-defaults' is not ported; its result on a GNU grep
        ;; host is `auto'.  See the option's definition above.
        (*grep-highlight-matches* 'auto))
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

    ))
