(define-library (schemacs progmodes grep)
  ;; A partial port of GNU Emacs's `lisp/progmodes/grep.el': what
  ;; `project.el` needs to build its ignore list and to read a file
  ;; pattern for `project-find-regexp`'s prefix-argument branch.
  ;;
  ;; Ported: the ignore options and histories, `grep-files-aliases`,
  ;; `grep--filter-list-by-dir`, `grep-find-ignored-files`,
  ;; `grep-read-files--default`, `grep-read-files`.
  ;;
  ;; **The grep commands and mode are not ported**: grep-mode, the
  ;; compilation integration, `grep`, `lgrep`, `rgrep`, `grep-compute-
  ;; defaults` and the rest of the file. `project-find-regexp` itself only
  ;; calls `grep-read-files`; it is reached through the seam in
  ;; `project.scm` until xref.el lands.
  ;;
  ;; **Representation departures**: the two history variables are
  ;; `<history>` records rather than lists, as every history is here;
  ;; `grep-find-ignored-files` has both a defcustom and a function in
  ;; Emacs 31 (a Lisp-2), so here the option is
  ;; `*grep-find-ignored-files*` and the function keeps Emacs's name.

  (import
    (scheme base)
    (only (guile) cdddr cadddr)
    (only (schemacs custom) define-custom)
    (only (schemacs diredc) *completion-ignored-extensions*)
    (only (schemacs vc vc) *vc-directory-exclusion-list*)
    (only (schemacs files)
          *file-name-at-point-functions* wildcard-to-regexp
          file-name-extension)
    (only (schemacs fileio) file-name-nondirectory file-directory-p)
    (only (schemacs buffer) major-mode buffer-file-name buffer-name)
    (only (schemacs symbol-props) get)
    (only (schemacs subr) run-hook-with-args-until-success split-string
          string-replace replace-regexp-in-string delete-dups delq)
    (only (schemacs search) string-match string-match-p)
    (only (schemacs fns) mapconcat mapcar concat)
    (only (schemacs minibuffer)
          make<history> history-entries completing-read format-prompt
          completion-table-merge completion-file-name-table))

  (export
   *grep-find-ignored-directories* *grep-find-ignored-files*
   *grep-files-aliases* grep-regexp-history grep-files-history
   *grep-read-files-function* grep-read-files--default grep-read-files
   grep--filter-list-by-dir grep-find-ignored-files)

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

    ))
