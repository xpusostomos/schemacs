(define-library (schemacs vc ediff-diff)
  ;; GNU Emacs's `lisp/vc/ediff-diff.el' (Emacs 31.1), ported whole.
  ;;
  ;; **What a reader has to know.**
  ;;
  ;;   * The util half this file calls - `ediff-unique-buffer-name`,
  ;;     `ediff-make-temp-file`, `ediff-get-diff-posn`,
  ;;     `ediff-empty-diff-region-p`, `ediff-whitespace-diff-region-p`,
  ;;     `ediff-make-bullet-proof-overlay`, `ediff-update-diffs`,
  ;;     `ediff-skip-unsuitable-frames` - lives in `ediff-util`, which
  ;;     imports this library. Guile libraries cannot be cyclic, so each
  ;;     is a seam parameter here (`*ediff-...-function*`, defaulting to
  ;;     a signalling stub) and `ediff-util` installs the real one as it
  ;;     loads. `ediff-looks-like-combined-merge` (ediff-merg, also
  ;;     above) is a seam for the same reason.
  ;;   * `ediff-defvar-local` is the tree's buffer-local accessor pair
  ;;     (the macro repeated; see ediff-init's header).
  ;;   * `ediff-set-actual-diff-options` is an ordinary function here;
  ;;     the C's `(fset ...)` placeholder at the top exists only because
  ;;     the defcustoms' `:set` runs before the real definition, which
  ;;     cannot happen at library load time in Scheme - the option
  ;;     `:set` fields name the function and it is defined before the
  ;;     first set.
  ;;   * `ediff-recurse-to-subdirectories` is `ediff-mult`'s buffer-local
  ;;     variable; read and written through its slot here.
  ;;   * `decode-coding-region` is not ported; the error path leaves the
  ;;     diff output as the process filter delivered it (a named
  ;;     departure - this tree's process layer decodes on the way in).
  (import
    (scheme base)
    (only (guile) parameterize syntax unsyntax quasisyntax syntax-case
          datum->syntax syntax->datum)
    (only (schemacs core syntax-macros) while-e)
    (only (schemacs custom) define-custom custom--setter)
    (only (schemacs symbol-props) put)
    (only (schemacs buffer) current-buffer *current-buffer*
          buffer-local-value set-buffer-local-value! get-buffer buffer-name
          with-current-buffer set-buffer erase-buffer make-overlay
          get-buffer-create)
    (only (schemacs editfns) point point-min point-max goto-char insert
          buffer-substring buffer-substring-no-properties insert-buffer-substring
          insert-before-markers forward-line save-excursion message format
          delete-region buffer-size buffer-string eobp)
    (only (schemacs cmds) end-of-line beginning-of-line)
    (only (schemacs replace) delete-matching-lines)
    (only (schemacs search) re-search-forward string-match match-beginning
          match-end)
    (only (schemacs subr) user-error run-hooks split-string delq)
    (only (schemacs data) string-to-number /= mod)
    (only (schemacs fns) vconcat nconc delete %length nth concat)
    (only (schemacs syntax) skip-chars-forward skip-syntax-forward
          syntax-table set-syntax-table with-syntax-table)
    (only (schemacs fileio) file-directory-p file-regular-p expand-file-name
          find-file-name-handler)
    (only (schemacs files) file-local-name file-local-copy file-name-unquote
          delete-file y-or-n-p)
    (only (schemacs fileio) file-name-nondirectory)
    (only (schemacs diredc) directory-files)
    (only (schemacs process) start-process set-process-sentinel
          set-process-filter kill-process process-status process-buffer
          get-buffer-process process-file delete-process)
    (only (schemacs callproc) call-process)
    (only (schemacs frame) window-start set-window-start)
    (only (schemacs window) switch-to-buffer get-buffer-window)
    (only (schemacs keyboard) sit-for)
    (only (schemacs help) substitute-command-keys)
    (only (schemacs xdisp) file-remote-p)
    (only (schemacs command) define-command)
    (only (schemacs eval) funcall)
    (only (schemacs vc ediff-init)
          ediff-buffer-A ediff-buffer-B ediff-buffer-C ediff-ancestor-buffer
          ediff-control-buffer ediff-diff-buffer set!ediff-diff-buffer
          ediff-fine-diff-buffer set!ediff-fine-diff-buffer
          ediff-error-buffer set!ediff-error-buffer ediff-tmp-buffer
          ediff-temp-file-A set!ediff-temp-file-A
          ediff-temp-file-B set!ediff-temp-file-B
          ediff-temp-file-C set!ediff-temp-file-C
          ediff-word-mode ediff-narrow-bounds ediff-state-of-merge
          set!ediff-state-of-merge ediff-number-of-differences
          ediff-current-difference ediff-use-faces ediff-highlight-all-diffs
          ediff-highlighting-style
          ediff-3way-job ediff-merge-job ediff-merge-with-ancestor-job
          ediff-3way-comparison-job ediff-diff3-job
          ediff-3way-job-value ediff-merge-job-value
          ediff-merge-with-ancestor-job-value ediff-3way-comparison-job-value
          ediff-diff3-job-value ediff-has-face-support-p
          ediff-get-value-according-to-buffer-type ediff-get-buffer
          ediff-get-fine-diff-vector ediff-set-fine-diff-vector
          ediff-no-fine-diffs-p ediff-mark-diff-as-space-only
          ediff-get-symbol-from-alist ediff-difference-vector-alist
          ediff-background-face ediff-overlay-put ediff-overlay-start
          ediff-overlay-end ediff-set-overlay-face ediff-buffer-live-p
          ediff-with-current-buffer ediff-abbreviate-file-name
          ediff-message-if-verbose ediff-file-size ediff-kill-buffer-carefully
          ediff-fine-diff-face-alist ediff-NO-DIFFERENCES
          ediff-clear-fine-differences-in-one-buffer
          ediff-barf-if-not-control-buffer ediff-job-name ediff-syntax-table
          ediff-coding-system-for-read ediff-coding-system-for-write))
  (export
   ediff-diff-program ediff-diff3-program ediff-shell ediff-cmp-program
   ediff-cmp-options ediff-diff-options ediff-ignore-case
   set!ediff-ignore-case ediff-ignore-case-option
   ediff-ignore-case-option3 ediff-actual-diff-options
   set!ediff-actual-diff-options ediff-custom-diff-program
   ediff-custom-diff-options ediff-match-diff3-line ediff-diff3-options
   ediff-actual-diff3-options set!ediff-actual-diff3-options
   ediff-diff3-ok-lines-regexp ediff-diff-status set!ediff-diff-status
   ediff-auto-refine set!ediff-auto-refine ediff-ignore-similar-regions
   ediff-whitespace
   set!ediff-ignore-similar-regions ediff-auto-refine-limit
   set!ediff-auto-refine-limit ediff-diff-ok-lines-regexp ediff-match-diff-line
   ediff-setup-diff-regions-function set!ediff-setup-diff-regions-function
   ediff-setup-diff-regions
   ediff-make-diff2-buffer ediff-setup-fine-diff-regions
   ediff-prepare-error-list ediff-extract-diffs
   ediff-convert-diffs-to-overlays ediff-set-diff-overlays-in-one-buffer
   ediff-make-fine-diffs ediff-install-fine-diff-if-necessary
   ediff-set-fine-diff-properties ediff-set-fine-diff-properties-in-one-buffer
   ediff-set-fine-overlays-for-combined-merge
   ediff-set-fine-overlays-in-one-buffer ediff-convert-fine-diffs-to-overlays
   ediff-get-diff3-group ediff-extract-diffs3 ediff-setup-diff-regions3
   ediff-exec-process ediff-process-filter ediff-process-sentinel
   ediff-forward-word-function set!ediff-forward-word-function
   ediff-whitespace set!ediff-whitespace ediff-word-1 set!ediff-word-1
   ediff-word-2 set!ediff-word-2 ediff-word-3 set!ediff-word-3
   ediff-word-4 set!ediff-word-4 ediff-forward-word ediff-wordify
   ediff-copy-to-buffer ediff-goto-word ediff-same-file-contents
   ediff-same-contents ediff-same-file-contents-lists
   ediff-delete-all-matches ediff-set-actual-diff-options
   ediff-set-diff-options ediff-toggle-ignore-case
   *ediff-unique-buffer-name-function* *ediff-make-temp-file-function*
   *ediff-get-diff-posn-function* *ediff-empty-diff-region-p-function*
   *ediff-whitespace-diff-region-p-function*
   *ediff-default-variant-function*
   *ediff-make-bullet-proof-overlay-function* *ediff-update-diffs-function*
   *ediff-skip-unsuitable-frames-function*
   *ediff-looks-like-combined-merge-function*)
  (begin

    (define-syntax ediff-defvar-local
      ;; The tree's `defvar-local`, repeated (ediff-init's header).
      (lambda (stx)
        (syntax-case stx ()
          ((_ name val)
           (let* ((n (syntax->datum #'name))
                  (setter (datum->syntax
                           stx
                           (string->symbol
                            (string-append "set!" (symbol->string n)))))
                  (key (datum->syntax stx (list 'quote n))))
             (quasisyntax
              (begin
                (define (#,(syntax name) . %buffer-arg)
                  (buffer-local-value
                   (if (pair? %buffer-arg) (car %buffer-arg) (current-buffer))
                   #,key #,(syntax val)))
                (define (#,setter value . %buffer-arg)
                  (set-buffer-local-value!
                   (if (pair? %buffer-arg) (car %buffer-arg) (current-buffer))
                   #,key value))
                (put #,key 'permanent-local #t))))))))

    ;; The seams to ediff-util/ediff-merg (see the header).
    (define (ediff--not-ported name)
      (lambda args
        (error "~a is not available: (schemacs vc ediff-util) is not loaded" name)))
    (define *ediff-unique-buffer-name-function*
      (make-parameter (ediff--not-ported 'ediff-unique-buffer-name)))
    (define *ediff-make-temp-file-function*
      (make-parameter (ediff--not-ported 'ediff-make-temp-file)))
    (define *ediff-get-diff-posn-function*
      (make-parameter (ediff--not-ported 'ediff-get-diff-posn)))
    (define *ediff-empty-diff-region-p-function*
      (make-parameter (ediff--not-ported 'ediff-empty-diff-region-p)))
    (define *ediff-whitespace-diff-region-p-function*
      (make-parameter (ediff--not-ported 'ediff-whitespace-diff-region-p)))
    (define *ediff-make-bullet-proof-overlay-function*
      (make-parameter (ediff--not-ported 'ediff-make-bullet-proof-overlay)))
    (define *ediff-update-diffs-function*
      (make-parameter (ediff--not-ported 'ediff-update-diffs)))
    (define *ediff-skip-unsuitable-frames-function*
      (make-parameter (ediff--not-ported 'ediff-skip-unsuitable-frames)))
    (define *ediff-looks-like-combined-merge-function*
      (make-parameter (ediff--not-ported 'ediff-looks-like-combined-merge)))

    (define *ediff-default-variant-function*
      ;; `ediff-merg.el`'s defcustom (that library is above this one).
      (make-parameter (lambda () 'combined)))

    (define (ediff-default-variant)
      ((*ediff-default-variant-function*)))


    ;; The C's `(fset 'ediff-set-actual-diff-options (lambda () nil))'
    ;; placeholder at `:44': the defcustoms' `:set' runs while they are
    ;; declared, before the real function can refer to the accessors it
    ;; writes, so a no-op stands here until the end of the library.
    (define (ediff-set-actual-diff-options) #f)

    ;; Options (`:30-200')
    (define-custom ediff-diff-program "diff"
      "Program to use for generating the differential of the two files."
      :type 'string :group 'ediff-diff)
    (define-custom ediff-diff3-program "diff3"
      "Program to be used for three-way comparison."
      :type 'string :group 'ediff-diff)
    (define-custom ediff-shell "sh"
      "The shell used to run diff and patch."
      :type 'string :group 'ediff-diff)
    (define-custom ediff-cmp-program "cmp"
      "Utility to use to determine if two files are identical."
      :type 'string :group 'ediff-diff)
    (define-custom ediff-cmp-options '()
      "Options to pass to `ediff-cmp-program'."
      :type '(repeat string) :group 'ediff-diff)
    (define (ediff-set-diff-options symbol value)
      ((custom--setter symbol) symbol value)
      (ediff-set-actual-diff-options))

    (define-custom ediff-diff-options ""
      "Options to pass to `ediff-diff-program'."
      :set ediff-set-diff-options :type 'string :group 'ediff-diff)
    (define-custom ediff-ignore-case-option "-i"
      "Option that causes the diff program to ignore case of letters."
      :type 'string :group 'ediff-diff)
    (define-custom ediff-ignore-case-option3 ""
      "Option that causes the diff3 program to ignore case of letters."
      :type 'string :group 'ediff-diff)
    (ediff-defvar-local ediff-ignore-case #f)
    (ediff-defvar-local ediff-actual-diff-options (ediff-diff-options))
    (define-custom ediff-custom-diff-program (ediff-diff-program)
      "Program to use for generating custom diff output for saving it in a file."
      :type 'string :group 'ediff-diff)
    (define-custom ediff-custom-diff-options "-c"
      "Options to pass to `ediff-custom-diff-program'."
      :type 'string :group 'ediff-diff)

    (define ediff-match-diff3-line "^====\\(.?\\)\r?$")
    (define-custom ediff-diff3-options ""
      "Options to pass to `ediff-diff3-program'."
      :set ediff-set-diff-options :type 'string :group 'ediff-diff)
    (ediff-defvar-local ediff-actual-diff3-options (ediff-diff3-options))
    (define-custom ediff-diff3-ok-lines-regexp
      "^\\([1-3]:\\|====\\|  \\|.*Warning *:\\|.*No newline\\|.*missing newline\\|^\r$\\)"
      "Regexp that matches normal output lines from `ediff-diff3-program'."
      :type 'regexp :group 'ediff-diff)
    (ediff-defvar-local ediff-diff-status "")

    ;; Fine differences
    (ediff-defvar-local ediff-auto-refine 'on)
    (ediff-defvar-local ediff-ignore-similar-regions #f)

    (ediff-defvar-local ediff-whitespace
      (string-append " \n\t\f\r" (string (integer->char #xa0))))
    ;; ^ " \n\t\f\r\240" (`ediff-diff.el:1239'): the characters
    ;; `skip-chars-forward' walks over to decide whether a diff region
    ;; is whitespace only. `\240' is the no-break space U+00A0.
    (ediff-defvar-local ediff-auto-refine-limit 14000)

    ;; General
    (define ediff-diff-ok-lines-regexp
      (concat
       "^\\("
       "[0-9,]+[acd][0-9,]+\r?$"
       "\\|[<>] "
       "\\|---"
       "\\|.*Warning *:"
       "\\|.*No +newline"
       "\\|.*missing +newline"
       "\\|^\r?$"
       "\\)"))

    (define ediff-match-diff-line
      (let ((x "\\([0-9]+\\)\\(\\|,\\([0-9]+\\)\\)"))
        (concat "^" x "\\([acd]\\)" x "\r?$")))

    (ediff-defvar-local ediff-setup-diff-regions-function #f)

    ;; Functions

    (define (ediff-setup-diff-regions file-A file-B file-C)
      ;; The C's `_file-C' is unused here.
      (if (string-match "^-[ciu]\\| -[ciu]\\|\\(^\\| \\)-[^- ]+[ciu]"
                        (ediff-diff-options))
          (error "Options `-c', `-u', and `-i' are not allowed in `ediff-diff-options'"))
      (or (ediff-buffer-live-p (ediff-diff-buffer))
          (set!ediff-diff-buffer
           (get-buffer-create ((*ediff-unique-buffer-name-function*)
                               "*ediff-diff" "*"))))
      (ediff-make-diff2-buffer (ediff-diff-buffer) file-A file-B)
      (ediff-prepare-error-list ediff-diff-ok-lines-regexp
                                (ediff-diff-buffer))
      (ediff-convert-diffs-to-overlays
       (ediff-extract-diffs (ediff-diff-buffer) (ediff-word-mode)
                            (ediff-narrow-bounds))))

    (define (ediff-make-diff2-buffer diff-buffer file1 file2)
      (let ((file1-size (ediff-file-size file1))
            (file2-size (ediff-file-size file2)))
        (cond ((not (number? file1-size))
               (message "Can't find file: %s"
                        (ediff-abbreviate-file-name file1))
               (sit-for 2)
               1)
              ((not (number? file2-size))
               (message "Can't find file: %s"
                        (ediff-abbreviate-file-name file2))
               (sit-for 2)
               1)
              (else
               (ediff-exec-process (ediff-diff-program) diff-buffer
                                   'synchronize
                                   (ediff-actual-diff-options) file1 file2)
               (message "")
               (ediff-with-current-buffer
                   diff-buffer (lambda () (buffer-size)))))))

    (define (ediff-setup-fine-diff-regions file-A file-B file-C reg-num)
      (or (ediff-buffer-live-p (ediff-fine-diff-buffer))
          (set!ediff-fine-diff-buffer
           (get-buffer-create ((*ediff-unique-buffer-name-function*)
                               "*ediff-fine-diff" "*"))))
      (let ((diff3-job (ediff-3way-job))
            (diff-program #f)
            (diff-options #f)
            (ok-regexp #f)
            (diff-list #f))
        (set! diff-program (if diff3-job (ediff-diff3-program)
                               (ediff-diff-program)))
        (set! diff-options (if diff3-job (ediff-actual-diff3-options)
                               (ediff-actual-diff-options)))
        (set! ok-regexp (if diff3-job (ediff-diff3-ok-lines-regexp)
                            ediff-diff-ok-lines-regexp))
        (ediff-message-if-verbose "Refining difference region %d ..."
                                  (+ 1 reg-num))
        (apply ediff-exec-process diff-program (ediff-fine-diff-buffer)
               'synchronize diff-options
               (if file-A file-A file-B)
               (if file-B file-B file-A)
               (list (if diff3-job (if file-C file-C file-B))))
        (ediff-prepare-error-list ok-regexp (ediff-fine-diff-buffer))
        (ediff-message-if-verbose "")
        (set! diff-list
              (if diff3-job
                  (ediff-extract-diffs3 (ediff-fine-diff-buffer)
                                        '3way-comparison 'word-mode)
                  (ediff-extract-diffs (ediff-fine-diff-buffer) 'word-mode)))
        (if diff3-job
            (cond ((not file-A)
                   (for-each (lambda (elt)
                               (vector-set! elt 0 #f)
                               (vector-set! elt 1 #f))
                             (cdr diff-list)))
                  ((not file-B)
                   (for-each (lambda (elt)
                               (vector-set! elt 2 #f)
                               (vector-set! elt 3 #f))
                             (cdr diff-list)))
                  ((not file-C)
                   (for-each (lambda (elt)
                               (vector-set! elt 4 #f)
                               (vector-set! elt 5 #f))
                             (cdr diff-list)))))
        (ediff-convert-fine-diffs-to-overlays diff-list reg-num)))

    (define (ediff-prepare-error-list ok-regexp diff-buff)
      (or (ediff-buffer-live-p (ediff-error-buffer))
          (set!ediff-error-buffer
           (get-buffer-create ((*ediff-unique-buffer-name-function*)
                               "*ediff-errors" "*"))))
      (ediff-with-current-buffer
          (ediff-error-buffer)
        (lambda ()
          (set-buffer-local-value! (current-buffer) 'buffer-undo-list #t)
          (erase-buffer)
          (insert (ediff-with-current-buffer diff-buff
                    (lambda () (buffer-string))))
          (goto-char (point-min))
          (delete-matching-lines ok-regexp)))
      (if (/= 0 (ediff-with-current-buffer (ediff-error-buffer)
                  (lambda () (buffer-size))))
          (let ((ctl-buf (ediff-control-buffer))
                (error-buf (ediff-error-buffer)))
            ((*ediff-skip-unsuitable-frames-function*))
            (switch-to-buffer error-buf)
            ;; `decode-coding-region' is not carried (see the header).
            (ediff-kill-buffer-carefully ctl-buf)
            (user-error "Errors in diff output.  Diff output is in %S"
                        diff-buff))))

    ;; BOUNDS specifies visibility bounds to use; WORD-MODE tells
    ;; whether we are in word mode; if so, also construct the vector of
    ;; diffs using word numbers. Handles diff-2 jobs.
    (define (ediff-extract-diffs diff-buffer word-mode . rest)
      (let ((bounds (and (pair? rest) (car rest)))
            (A-buffer (ediff-buffer-A))
            (B-buffer (ediff-buffer-B))
            (C-buffer (ediff-buffer-C))
            (a-prev 1) (a-prev-pt #f)
            (b-prev 1) (b-prev-pt #f)
            (c-prev 1) (c-prev-pt #f)
            (diff-list #f) (shift-A #f) (shift-B #f))
        (set! diff-list (cons (if word-mode 'words 'points) '()))
        (if bounds
            (begin
              (set! shift-A
                    (ediff-overlay-start
                     (ediff-get-value-according-to-buffer-type 'A bounds)))
              (set! shift-B
                    (ediff-overlay-start
                     (ediff-get-value-according-to-buffer-type 'B bounds)))))
        (ediff-with-current-buffer A-buffer
          (lambda () (goto-char (if shift-A shift-A (point-min)))))
        (ediff-with-current-buffer B-buffer
          (lambda () (goto-char (if shift-B shift-B (point-min)))))
        (if (ediff-buffer-live-p C-buffer)
            (ediff-with-current-buffer C-buffer
              (lambda () (goto-char (point-min)))))
        (ediff-with-current-buffer
            diff-buffer
          (lambda ()
            (goto-char (point-min))
            (while-e (re-search-forward ediff-match-diff-line #f #t)
              (let* ((a-begin (string-to-number
                               (buffer-substring (match-beginning 1)
                                                 (match-end 1))))
                     (a-end (let ((b (match-beginning 3))
                                  (e (match-end 3)))
                              (if b
                                  (string-to-number (buffer-substring b e))
                                  a-begin)))
                     (diff-type (buffer-substring (match-beginning 4)
                                                  (match-end 4)))
                     (b-begin (string-to-number
                               (buffer-substring (match-beginning 5)
                                                 (match-end 5))))
                     (b-end (let ((b (match-beginning 7))
                                  (e (match-end 7)))
                              (if b
                                  (string-to-number (buffer-substring b e))
                                  b-begin)))
                     (a-begin-pt #f) (a-end-pt #f)
                     (b-begin-pt #f) (b-end-pt #f)
                     (c-begin 0) (c-end 0)
                     (c-begin-pt #f) (c-end-pt #f))
                (if (string=? diff-type "a")
                    (begin (set! b-end (+ b-end 1))
                           (set! a-begin (+ a-begin 1))
                           (set! a-end a-begin))
                    (if (string=? diff-type "d")
                        (begin (set! a-end (+ a-end 1))
                               (set! b-begin (+ b-begin 1))
                               (set! b-end b-begin))
                        (begin (set! a-end (+ a-end 1))
                               (set! b-end (+ b-end 1)))))
                (if (eq? (ediff-default-variant) 'default-B)
                    (begin (set! c-begin b-begin) (set! c-end b-end))
                    (begin (set! c-begin a-begin) (set! c-end a-end)))
                (if word-mode
                    (begin
                      (set! diff-list
                            (nconc
                             diff-list
                             (list
                              (if (ediff-buffer-live-p C-buffer)
                                  (vector (- a-begin a-prev)
                                          (- a-end a-begin)
                                          (- b-begin b-prev)
                                          (- b-end b-begin)
                                          (- c-begin c-prev)
                                          (- c-end c-begin)
                                          #f #f
                                          #f #f #f)
                                  (vector (- a-begin a-prev)
                                          (- a-end a-begin)
                                          (- b-begin b-prev)
                                          (- b-end b-begin)
                                          #f #f
                                          #f #f
                                          #f #f #f)))))
                      (set! a-prev a-end)
                      (set! b-prev b-end)
                      (set! c-prev c-end))
                    (begin
                      (ediff-with-current-buffer
                          A-buffer
                        (lambda ()
                          (goto-char (or a-prev-pt shift-A (point-min)))
                          (forward-line (- a-begin a-prev))
                          (set! a-begin-pt (point))
                          (forward-line (- a-end a-begin))
                          (set! a-end-pt (point))
                          (set! a-prev a-end)
                          (set! a-prev-pt a-end-pt)))
                      (ediff-with-current-buffer
                          B-buffer
                        (lambda ()
                          (goto-char (or b-prev-pt shift-B (point-min)))
                          (forward-line (- b-begin b-prev))
                          (set! b-begin-pt (point))
                          (forward-line (- b-end b-begin))
                          (set! b-end-pt (point))
                          (set! b-prev b-end)
                          (set! b-prev-pt b-end-pt)))
                      (if (ediff-buffer-live-p C-buffer)
                          (ediff-with-current-buffer
                              C-buffer
                            (lambda ()
                              (goto-char (or c-prev-pt (point-min)))
                              (forward-line (- c-begin c-prev))
                              (set! c-begin-pt (point))
                              (forward-line (- c-end c-begin))
                              (set! c-end-pt (point))
                              (set! c-prev c-end)
                              (set! c-prev-pt c-end-pt))))
                      (set! diff-list
                            (nconc
                             diff-list
                             (list
                              (if (ediff-buffer-live-p C-buffer)
                                  (vector
                                   a-begin-pt a-end-pt b-begin-pt b-end-pt
                                   c-begin-pt c-end-pt
                                   #f #f
                                   (if (eq? (ediff-default-variant) 'default-B)
                                       'A 'B)
                                   (ediff-default-variant)
                                   #f)
                                  (vector a-begin-pt a-end-pt
                                          b-begin-pt b-end-pt
                                          #f #f
                                          #f #f
                                          #f #f #f)))))))
                ))))
        diff-list))

    (define (ediff-convert-diffs-to-overlays diff-list)
      (ediff-set-diff-overlays-in-one-buffer 'A diff-list)
      (ediff-set-diff-overlays-in-one-buffer 'B diff-list)
      (if (ediff-3way-job-value) (ediff-set-diff-overlays-in-one-buffer 'C diff-list))
      (if (ediff-merge-with-ancestor-job-value)
          (ediff-set-diff-overlays-in-one-buffer 'Ancestor diff-list))
      (if (ediff-merge-job-value)
          (set!ediff-state-of-merge
           (list->vector
            (map (lambda (elt)
                   (let ((state-of-merge (vector-ref elt 9))
                         (state-of-ancestor (vector-ref elt 10)))
                     (vector (if state-of-merge (format "%S" state-of-merge))
                             state-of-ancestor)))
                 (cdr diff-list)))))
      (message "Processing difference regions ... done"))

    (define (ediff-set-diff-overlays-in-one-buffer buf-type diff-list)
      (let* ((current-diff -1)
             (buff (ediff-get-buffer buf-type))
             (ctl-buf (ediff-control-buffer))
             (diff-list-type (car diff-list))
             (shift (ediff-overlay-start
                     (ediff-get-value-according-to-buffer-type
                      buf-type (ediff-narrow-bounds))))
             (limit (ediff-overlay-end
                     (ediff-get-value-according-to-buffer-type
                      buf-type (ediff-narrow-bounds))))
             (diff-overlay-list '())
             (list-element #f)
             (total-diffs 0)
             (begin 0) (end 0) (pt-saved #f) (overlay #f) (state-of-diff #f))
        (set! diff-list (cdr diff-list))
        (set! total-diffs (%length diff-list))
        (ediff-with-current-buffer buff (lambda () (set! pt-saved shift)))
        (while-e (pair? diff-list)
          (set! current-diff (+ 1 current-diff))
          (set! list-element (car diff-list))
          (set! begin (vector-ref list-element
                                  (cond ((eq? buf-type 'A) 0)
                                        ((eq? buf-type 'B) 2)
                                        ((eq? buf-type 'C) 4)
                                        (else 6))))
          (set! end (vector-ref list-element
                                (cond ((eq? buf-type 'A) 1)
                                      ((eq? buf-type 'B) 3)
                                      ((eq? buf-type 'C) 5)
                                      (else 7))))
          (set! state-of-diff (vector-ref list-element 8))
          (cond ((and (not (eq? buf-type state-of-diff))
                      (not (eq? buf-type 'Ancestor))
                      (memq state-of-diff '(A B C)))
                 (set! state-of-diff
                       (car (delq buf-type
                                  (delq state-of-diff (list 'A 'B 'C)))))
                 (set! state-of-diff (format "=diff(%S)" state-of-diff)))
                (else (set! state-of-diff #f)))
          (if (eq? diff-list-type 'words)
              (begin
                (ediff-with-current-buffer buff
                  (lambda () (goto-char pt-saved)))
                (ediff-with-current-buffer
                    ctl-buf
                  (lambda ()
                    (set! begin (ediff-goto-word (+ 1 begin) buff))
                    (set! end (ediff-goto-word end buff 'end))))
                (if (> end limit) (set! end limit))
                (if (> begin end) (set! begin end))
                (set! pt-saved (ediff-with-current-buffer buff
                                 (lambda () (point))))))
          (set! overlay ((*ediff-make-bullet-proof-overlay-function*)
                         begin end buff))
          (ediff-overlay-put overlay 'ediff-diff-num current-diff)
          (if (and (ediff-has-face-support-p)
                   (ediff-use-faces) (ediff-highlight-all-diffs))
              (ediff-set-overlay-face
               overlay (ediff-background-face buf-type current-diff)))
          (if (= 0 (mod current-diff 10))
              (message "Buffer %S: Processing difference region %d of %d"
                       buf-type current-diff total-diffs))
          (set! diff-overlay-list
                (nconc diff-overlay-list
                       (list (vector overlay #f #f state-of-diff))))
          (set! diff-list (cdr diff-list)))
        (set-buffer-local-value!
         (current-buffer)
         (ediff-get-symbol-from-alist buf-type ediff-difference-vector-alist)
         (list->vector diff-overlay-list))))

    (define (ediff-make-fine-diffs . rest)
      (let ((n (and (pair? rest) (car rest)))
            (flag (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (or n (set! n (ediff-current-difference)))
        (if (< (ediff-number-of-differences) 1)
            (error ediff-NO-DIFFERENCES))
        (if (ediff-word-mode)
            (begin (set! flag 'skip) (set!ediff-auto-refine 'nix)))
        (or (< n 0)
            (>= n (ediff-number-of-differences))
            (let ((tmp-buffer (get-buffer-create ediff-tmp-buffer))
                  (file-A (ediff-temp-file-A))
                  (file-B (ediff-temp-file-B))
                  (file-C (ediff-temp-file-C))
                  (empty-A ((*ediff-empty-diff-region-p-function*) n 'A))
                  (empty-B ((*ediff-empty-diff-region-p-function*) n 'B))
                  (empty-C ((*ediff-empty-diff-region-p-function*) n 'C))
                  (whitespace-A ((*ediff-whitespace-diff-region-p-function*) n 'A))
                  (whitespace-B ((*ediff-whitespace-diff-region-p-function*) n 'B))
                  (whitespace-C ((*ediff-whitespace-diff-region-p-function*) n 'C))
                  (cumulative-fine-diff-length 0))
              (cond
               ((> (%length (delq #f (list empty-A empty-B empty-C))) 1)
                (if (and ((*ediff-looks-like-combined-merge-function*) n)
                         (ediff-merge-job-value))
                    (ediff-set-fine-overlays-in-one-buffer 'C #f n))
                (if (ediff-3way-comparison-job)
                    (ediff-message-if-verbose
                     "Region %d is empty in all buffers but %S"
                     (+ 1 n)
                     (cond ((not empty-A) 'A)
                           ((not empty-B) 'B)
                           ((not empty-C) 'C)))
                    (ediff-message-if-verbose
                     "Region %d in buffer %S is empty"
                     (+ 1 n)
                     (cond (empty-A 'A)
                           (empty-B 'B)
                           (empty-C 'C))))
                (if (and whitespace-A whitespace-B whitespace-C)
                    (ediff-mark-diff-as-space-only n #t)
                    (ediff-mark-diff-as-space-only n #f)))
               ((and (eq? flag 'noforce) (ediff-get-fine-diff-vector n 'A))
                (if (ediff-no-fine-diffs-p n)
                    (message
                     "Only white-space differences in region %d %s"
                     (+ 1 n)
                     (cond ((eq? (ediff-no-fine-diffs-p n) 'A)
                            "in buffers B & C")
                           ((eq? (ediff-no-fine-diffs-p n) 'B)
                            "in buffers A & C")
                           ((eq? (ediff-no-fine-diffs-p n) 'C)
                            "in buffers A & B")
                           (else "")))))
               ((eq? flag 'skip)
                (or (ediff-get-fine-diff-vector n 'A)
                    (memq (ediff-auto-refine) '(off nix))
                    (ediff-message-if-verbose
                     "Region %d exceeds the auto-refinement limit. Type `%s' to refine"
                     (+ 1 n)
                     (substitute-command-keys
                      "\\[ediff-make-or-kill-fine-diffs]"))))
               (else
                (ediff-wordify ((*ediff-get-diff-posn-function*) 'A 'beg n)
                               ((*ediff-get-diff-posn-function*) 'A 'end n)
                               (ediff-buffer-A) tmp-buffer
                               (ediff-control-buffer))
                (set! file-A
                      ((*ediff-make-temp-file-function*)
                       tmp-buffer "fineDiffA" file-A))
                (ediff-wordify ((*ediff-get-diff-posn-function*) 'B 'beg n)
                               ((*ediff-get-diff-posn-function*) 'B 'end n)
                               (ediff-buffer-B) tmp-buffer
                               (ediff-control-buffer))
                (set! file-B
                      ((*ediff-make-temp-file-function*)
                       tmp-buffer "fineDiffB" file-B))
                (if (ediff-3way-job-value)
                    (begin
                      (ediff-wordify ((*ediff-get-diff-posn-function*) 'C 'beg n)
                                     ((*ediff-get-diff-posn-function*) 'C 'end n)
                                     (ediff-buffer-C) tmp-buffer
                                     (ediff-control-buffer))
                      (set! file-C
                            ((*ediff-make-temp-file-function*)
                             tmp-buffer "fineDiffC" file-C))))
                (set!ediff-temp-file-A file-A)
                (set!ediff-temp-file-B file-B)
                (set!ediff-temp-file-C file-C)
                (cond ((and (ediff-3way-job-value) whitespace-A)
                       (ediff-setup-fine-diff-regions #f file-B file-C n))
                      ((and (ediff-3way-job-value) whitespace-B)
                       (ediff-setup-fine-diff-regions file-A #f file-C n))
                      ((and (ediff-3way-job-value) whitespace-C)
                       (ediff-setup-fine-diff-regions file-A file-B #f n))
                      (else
                       (ediff-setup-fine-diff-regions file-A file-B file-C n)))
                (set! cumulative-fine-diff-length
                      (+ (%length (ediff-get-fine-diff-vector n 'A))
                         (%length (ediff-get-fine-diff-vector n 'B))
                         (if (and file-C (not (ediff-merge-job-value)))
                             (%length (ediff-get-fine-diff-vector n 'C))
                             0)))
                (cond ((or (and whitespace-A whitespace-B whitespace-C)
                           (and (not whitespace-A)
                                (not whitespace-B)
                                (not (and (ediff-3way-job-value) whitespace-C))
                                (= cumulative-fine-diff-length 0)))
                       (ediff-mark-diff-as-space-only n #t)
                       (ediff-message-if-verbose
                        "Only white-space differences in region %d" (+ 1 n)))
                      ((= cumulative-fine-diff-length 0)
                       (ediff-message-if-verbose
                        "Only white-space differences in region %d %s"
                        (+ 1 n)
                        (cond (whitespace-A
                               (ediff-mark-diff-as-space-only n 'A)
                               "in buffers B & C")
                              (whitespace-B
                               (ediff-mark-diff-as-space-only n 'B)
                               "in buffers A & C")
                              (whitespace-C
                               (ediff-mark-diff-as-space-only n 'C)
                               "in buffers A & B"))))
                      (else (ediff-mark-diff-as-space-only n #f)))))
              (ediff-set-fine-diff-properties n)))))

    (define (ediff-install-fine-diff-if-necessary n)
      (cond ((and (eq? (ediff-auto-refine) 'on)
                  (ediff-use-faces)
                  (not (eq? (ediff-highlighting-style) 'off))
                  (not (eq? (ediff-highlighting-style) 'ascii)))
             (if (and (> ediff-auto-refine-limit
                         (- ((*ediff-get-diff-posn-function*) 'A 'end n)
                            ((*ediff-get-diff-posn-function*) 'A 'beg n)))
                      (> ediff-auto-refine-limit
                         (- ((*ediff-get-diff-posn-function*) 'B 'end n)
                            ((*ediff-get-diff-posn-function*) 'B 'beg n))))
                 (ediff-make-fine-diffs n 'noforce)
                 (ediff-make-fine-diffs n 'skip)))
            ((eq? (ediff-auto-refine) 'off)
             (ediff-make-fine-diffs n 'skip))))

    (define (ediff-set-fine-diff-properties n . rest)
      (let ((default (and (pair? rest) (car rest))))
        (or (not (ediff-has-face-support-p))
            (< n 0)
            (>= n (ediff-number-of-differences))
            (begin
              (ediff-set-fine-diff-properties-in-one-buffer 'A n default)
              (ediff-set-fine-diff-properties-in-one-buffer 'B n default)
              (if (ediff-3way-job-value)
                  (ediff-set-fine-diff-properties-in-one-buffer 'C n default))))))

    (define (ediff-set-fine-diff-properties-in-one-buffer buf-type n . rest)
      (let ((default (and (pair? rest) (car rest)))
            (fine-diff-vector (ediff-get-fine-diff-vector n buf-type))
            (face #f))
        (set! face (if default
                       #f
                       (ediff-get-symbol-from-alist
                        buf-type ediff-fine-diff-face-alist)))
        (for-each (lambda (overl) (ediff-set-overlay-face overl face))
                  (if fine-diff-vector (vector->list fine-diff-vector) '()))))

    (define (ediff-set-fine-overlays-for-combined-merge diff-list reg-num)
      (let ((overlay #f) (overlay-list '()))
        (while-e (pair? diff-list)
          (guard (e (#t (set! overlay "")))
            (set! overlay
                  ((*ediff-make-bullet-proof-overlay-function*)
                   (nth 0 diff-list) (nth 1 diff-list) (ediff-buffer-C))))
          (set! overlay-list (cons overlay overlay-list))
          (if (> (%length diff-list) 1)
              (set! diff-list (cdr (cdr diff-list)))
              (error "Corrupt list of delimiter regions")))
        (set! overlay-list (reverse overlay-list))
        (ediff-set-fine-diff-vector reg-num 'C (list->vector overlay-list))))

    (define (ediff-set-fine-overlays-in-one-buffer buf-type diff-list region-num)
      (let* ((current-diff -1)
             (reg-start ((*ediff-get-diff-posn-function*) buf-type 'beg region-num))
             (buff (ediff-get-buffer buf-type))
             (ctl-buf (ediff-control-buffer))
             (combined-merge-diff-list #f)
             (diff-overlay-list '())
             (list-element #f)
             (begin 0) (end 0) (overlay #f))
        (ediff-clear-fine-differences-in-one-buffer region-num buf-type)
        (set! diff-list (cdr diff-list))
        (ediff-with-current-buffer buff (lambda () (goto-char reg-start)))
        (if (and (ediff-merge-job-value) (eq? buf-type 'C)
                 (set! combined-merge-diff-list
                       ((*ediff-looks-like-combined-merge-function*) region-num)))
            (ediff-set-fine-overlays-for-combined-merge
             combined-merge-diff-list region-num)
            (begin
              (while-e (pair? diff-list)
                (set! current-diff (+ 1 current-diff))
                (set! list-element (car diff-list))
                (set! begin (vector-ref list-element
                                        (cond ((eq? buf-type 'A) 0)
                                              ((eq? buf-type 'B) 2)
                                              (else 4))))
                (set! end (vector-ref list-element
                                      (cond ((eq? buf-type 'A) 1)
                                            ((eq? buf-type 'B) 3)
                                            (else 5))))
                (if (not (or begin end))
                    #f
                    (begin
                      (ediff-with-current-buffer
                          ctl-buf
                        (lambda ()
                          (set! begin (ediff-goto-word (+ 1 begin) buff))
                          (set! end (ediff-goto-word end buff 'end))))
                      (set! overlay
                            ((*ediff-make-bullet-proof-overlay-function*)
                             begin end buff))
                      (set! diff-overlay-list
                            (nconc diff-overlay-list (list overlay)))))
                (set! diff-list (cdr diff-list)))
              (ediff-set-fine-diff-vector
               region-num buf-type (list->vector diff-overlay-list))))))

    (define (ediff-convert-fine-diffs-to-overlays diff-list region-num)
      (ediff-set-fine-overlays-in-one-buffer 'A diff-list region-num)
      (ediff-set-fine-overlays-in-one-buffer 'B diff-list region-num)
      (if (ediff-3way-job-value)
          (ediff-set-fine-overlays-in-one-buffer 'C diff-list region-num)))

    ;; Stolen from emerge.el.
    (define (ediff-get-diff3-group file)
      (save-excursion
        (re-search-forward
         (concat "^" file ":\\([0-9]+\\)\\(,\\([0-9]+\\)\\)?\\([ac]\\)\r?$"))
        (forward-line 2)
        (if (string=? (buffer-substring (match-beginning 4) (match-end 4)) "c")
            (if (match-beginning 2)
                (list (string-to-number
                       (buffer-substring (match-beginning 1) (match-end 1)))
                      (+ 1 (string-to-number
                            (buffer-substring (match-beginning 3) (match-end 3)))))
                (let ((x (string-to-number
                          (buffer-substring (match-beginning 1) (match-end 1)))))
                  (list x (+ 1 x))))
            (let ((x (+ 1 (string-to-number
                           (buffer-substring (match-beginning 1) (match-end 1))))))
              (list x x)))))

    (define (ediff-extract-diffs3 diff-buffer word-mode three-way-comp . rest)
      (let ((bounds (and (pair? rest) (car rest)))
            (A-buffer (ediff-buffer-A))
            (B-buffer (ediff-buffer-B))
            (C-buffer (ediff-buffer-C))
            (anc-buffer (ediff-ancestor-buffer))
            (a-prev 1) (a-prev-pt #f)
            (b-prev 1) (b-prev-pt #f)
            (c-prev 1) (c-prev-pt #f)
            (anc-prev 1)
            (diff-list #f) (shift-A #f) (shift-B #f) (shift-C #f)
            (A-idx "1")
            (B-idx (if three-way-comp "2" "3"))
            (C-idx (if three-way-comp "3" "2")))
        (set! diff-list (cons (if word-mode 'words 'points) '()))
        (if bounds
            (begin
              (set! shift-A
                    (ediff-overlay-start
                     (ediff-get-value-according-to-buffer-type 'A bounds)))
              (set! shift-B
                    (ediff-overlay-start
                     (ediff-get-value-according-to-buffer-type 'B bounds)))
              (set! shift-C
                    (if three-way-comp
                        (ediff-overlay-start
                         (ediff-get-value-according-to-buffer-type 'C bounds))))))
        (ediff-with-current-buffer A-buffer
          (lambda () (goto-char (if shift-A shift-A (point-min)))))
        (ediff-with-current-buffer B-buffer
          (lambda () (goto-char (if shift-B shift-B (point-min)))))
        (if three-way-comp
            (ediff-with-current-buffer C-buffer
              (lambda () (goto-char (if shift-C shift-C (point-min))))))
        (if (ediff-buffer-live-p anc-buffer)
            (ediff-with-current-buffer anc-buffer
              (lambda () (goto-char (point-min)))))
        (ediff-with-current-buffer
            diff-buffer
          (lambda ()
            (goto-char (point-min))
            (while-e (re-search-forward ediff-match-diff3-line #f #t)
              (forward-line 2)
              (let ((agreement (buffer-substring (match-beginning 1)
                                                 (match-end 1))))
                (if (or three-way-comp (not (string=? agreement C-idx)))
                    (let* ((a-begin (car (ediff-get-diff3-group A-idx)))
                           (a-end (nth 1 (ediff-get-diff3-group A-idx)))
                           (b-begin (car (ediff-get-diff3-group B-idx)))
                           (b-end (nth 1 (ediff-get-diff3-group B-idx)))
                           (c-or-anc-begin (car (ediff-get-diff3-group C-idx)))
                           (c-or-anc-end (nth 1 (ediff-get-diff3-group C-idx)))
                           (state-of-merge
                            (cond ((string=? agreement A-idx) 'prefer-A)
                                  ((string=? agreement B-idx) 'prefer-B)
                                  (else (ediff-default-variant))))
                           (state-of-diff-merge
                            (if (memq state-of-merge '(default-A prefer-A))
                                'B 'A))
                           (state-of-diff-comparison
                            (cond ((string=? agreement A-idx) 'A)
                                  ((string=? agreement B-idx) 'B)
                                  ((string=? agreement C-idx) 'C)))
                           (state-of-ancestor
                            (= c-or-anc-begin c-or-anc-end))
                           (c-begin 0) (c-end 0)
                           (a-begin-pt #f) (a-end-pt #f)
                           (b-begin-pt #f) (b-end-pt #f)
                           (c-begin-pt #f) (c-end-pt #f)
                           (anc-begin-pt #f) (anc-end-pt #f))
                      (cond (three-way-comp
                             (set! c-begin c-or-anc-begin)
                             (set! c-end c-or-anc-end))
                            ((eq? (ediff-default-variant) 'default-B)
                             (set! c-begin b-begin)
                             (set! c-end b-end))
                            (else
                             (set! c-begin a-begin)
                             (set! c-end a-end)))
                      (if word-mode
                          (begin
                            (set! diff-list
                                  (nconc diff-list
                                         (list (vector
                                                (- a-begin a-prev)
                                                (- a-end a-begin)
                                                (- b-begin b-prev)
                                                (- b-end b-begin)
                                                (- c-begin c-prev)
                                                (- c-end c-begin)
                                                #f #f #f #f #f))))
                            (set! a-prev a-end)
                            (set! b-prev b-end)
                            (set! c-prev c-end))
                          (begin
                            (ediff-with-current-buffer
                                A-buffer
                              (lambda ()
                                (goto-char (or a-prev-pt shift-A (point-min)))
                                (forward-line (- a-begin a-prev))
                                (set! a-begin-pt (point))
                                (forward-line (- a-end a-begin))
                                (set! a-end-pt (point))
                                (set! a-prev a-end)
                                (set! a-prev-pt a-end-pt)))
                            (ediff-with-current-buffer
                                B-buffer
                              (lambda ()
                                (goto-char (or b-prev-pt shift-B (point-min)))
                                (forward-line (- b-begin b-prev))
                                (set! b-begin-pt (point))
                                (forward-line (- b-end b-begin))
                                (set! b-end-pt (point))
                                (set! b-prev b-end)
                                (set! b-prev-pt b-end-pt)))
                            (ediff-with-current-buffer
                                C-buffer
                              (lambda ()
                                (goto-char (or c-prev-pt shift-C (point-min)))
                                (forward-line (- c-begin c-prev))
                                (set! c-begin-pt (point))
                                (forward-line (- c-end c-begin))
                                (set! c-end-pt (point))
                                (set! c-prev c-end)
                                (set! c-prev-pt c-end-pt)))
                            (if (ediff-buffer-live-p anc-buffer)
                                (ediff-with-current-buffer
                                    anc-buffer
                                  (lambda ()
                                    (forward-line (- c-or-anc-begin anc-prev))
                                    (set! anc-begin-pt (point))
                                    (forward-line
                                     (- c-or-anc-end c-or-anc-begin))
                                    (set! anc-end-pt (point))
                                    (set! anc-prev c-or-anc-end))))
                            (set! diff-list
                                  (nconc
                                   diff-list
                                   (if three-way-comp
                                       (list (vector
                                              a-begin-pt a-end-pt
                                              b-begin-pt b-end-pt
                                              c-begin-pt c-end-pt
                                              #f #f
                                              state-of-diff-comparison
                                              #f #f))
                                       (list
                                        (vector a-begin-pt a-end-pt
                                                b-begin-pt b-end-pt
                                                c-begin-pt c-end-pt
                                                anc-begin-pt anc-end-pt
                                                state-of-diff-merge
                                                state-of-merge
                                                state-of-ancestor)))))))))))))
        diff-list))

    (define (ediff-setup-diff-regions3 file-A file-B file-C)
      (if (string-match "^-i\\| -i\\|\\(^\\| \\)-[^- ]+i"
                        (ediff-diff-options))
          (error "Option `-i' is not allowed in `ediff-diff3-options'"))
      (or (ediff-buffer-live-p (ediff-diff-buffer))
          (set!ediff-diff-buffer
           (get-buffer-create ((*ediff-unique-buffer-name-function*)
                               "*ediff-diff" "*"))))
      (message "Computing differences ...")
      (apply ediff-exec-process (ediff-diff3-program) (ediff-diff-buffer)
             'synchronize (ediff-actual-diff3-options)
             (cons file-A (if (ediff-merge-with-ancestor-job-value)
                              (list file-C file-B)
                              (list file-B file-C))))
      (ediff-prepare-error-list (ediff-diff3-ok-lines-regexp)
                                (ediff-diff-buffer))
      (ediff-convert-diffs-to-overlays
       (ediff-extract-diffs3 (ediff-diff-buffer) (ediff-word-mode)
                             (ediff-3way-comparison-job)
                             (ediff-narrow-bounds))))

    (define (ediff-exec-process program buffer synch options . files)
      (let ((coding-system-for-read
             (if (string-match "buffer"
                               (symbol->string (ediff-job-name)))
                 (ediff-coding-system-for-write)
                 (ediff-coding-system-for-read)))
            (args '()))
        (set! args (append (split-string options)
                           (map (lambda (file)
                                  (and (string? file)
                                       (file-name-unquote
                                        (or (file-local-copy file) file))))
                                files)))
        (set! args (delete "" (delq #f args)))
        (or (string-match "buffer" (symbol->string (ediff-job-name)))
            (eq? buffer (ediff-fine-diff-buffer))
            (set! args (delete "--binary" args)))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (with-current-buffer buffer
              (erase-buffer)
              (set-buffer-local-value! (current-buffer) 'default-directory "/")
              (if synch
                  (apply call-process program #f buffer #f args)
                  (begin
                    (let ((proc (get-buffer-process buffer)))
                      (if proc (kill-process proc)))
                    (let ((proc (apply start-process "Custom Diff" buffer
                                       program args)))
                      (set-buffer-local-value! (current-buffer)
                                               'mode-line-process '(":%s"))
                      (set-process-sentinel proc ediff-process-sentinel)
                      (set-process-filter proc ediff-process-filter))))))
          (lambda () #f))))

    (define (ediff-process-filter proc string)
      ;; `shell-command-filter` from simple.el, copied by the C for XEmacs.
      (let* ((obuf (current-buffer))
             (buffer (process-buffer proc))
             (opoint #f)
             (window (get-buffer-window buffer))
             (pos (and window (window-start window))))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (set-buffer buffer)
            (or (= (point) (point-max)) (set! opoint (point)))
            (goto-char (point-max))
            (insert-before-markers string))
          (lambda ()
            (if (and window pos) (set-window-start window pos))
            (if opoint (goto-char opoint))
            (set-buffer obuf)))))

    (define (ediff-process-sentinel process _signal)
      (if (and (memq (process-status process) '(exit signal))
               (buffer-name (process-buffer process)))
          (begin
            (with-current-buffer (process-buffer process)
              (set-buffer-local-value! (current-buffer)
                                       'mode-line-process #f))
            (delete-process process))))

    ;; Word functions used to refine the current diff
    (ediff-defvar-local ediff-forward-word-function ediff-forward-word)
    (ediff-defvar-local ediff-whitespace " \n\t\f\r\u00a0")
    (ediff-defvar-local ediff-word-1 "-[:word:]_")
    (ediff-defvar-local ediff-word-2 "0-9.,")
    (ediff-defvar-local ediff-word-3 "`'?!:;\"{}[]()")
    (ediff-defvar-local ediff-word-4
      (concat "^" (ediff-word-1) (ediff-word-2) (ediff-word-3)
              (ediff-whitespace)))

    (define (ediff-forward-word)
      "Move point one word forward."
      (or (> (+ (skip-chars-forward (ediff-word-1))
                (skip-syntax-forward "w"))
             0)
          (> (skip-chars-forward (ediff-word-2)) 0)
          (> (skip-chars-forward (ediff-word-3)) 0)
          (> (skip-chars-forward (ediff-word-4)) 0)))

    (define (ediff-wordify beg end in-buffer out-buffer . rest)
      (let* ((control-buf (and (pair? rest) (car rest)))
             (forward-word-function
              (if control-buf
                  (ediff-with-current-buffer
                      control-buf (lambda () (ediff-forward-word-function)))
                  (ediff-forward-word-function)))
             (inbuf-syntax-tbl #f)
             (sv-point #f)
             (diff-string #f))
        (with-current-buffer in-buffer
          (set! inbuf-syntax-tbl
                (if control-buf
                    (ediff-with-current-buffer
                        control-buf (lambda () (ediff-syntax-table)))
                    (syntax-table)))
          (set! diff-string (buffer-substring-no-properties beg end)))
        (with-current-buffer out-buffer
          ;; A nil table means "the current one" (the C's slot is nil
          ;; until setup); `set-syntax-table' here wants a table.
          (set-syntax-table (or inbuf-syntax-tbl (syntax-table)))
          (erase-buffer)
          (insert diff-string)
          (goto-char (point-min))
          (skip-chars-forward (ediff-whitespace))
          (delete-region (point-min) (point))
          (while-e (not (eobp))
            (funcall forward-word-function)
            (set! sv-point (point))
            (skip-chars-forward (ediff-whitespace))
            (delete-region sv-point (point))
            (insert "\n")))))

    (define (ediff-copy-to-buffer beg end in-buffer out-buffer)
      (with-current-buffer out-buffer
        (erase-buffer)
        (insert-buffer-substring in-buffer beg end)
        (goto-char (point-min))))

    (define (ediff-goto-word n buf . rest)
      (let ((flag (and (pair? rest) (car rest)))
            (fwd-word-fun (ediff-forward-word-function))
            (syntax-tbl (or (ediff-syntax-table) (syntax-table))))
        (ediff-with-current-buffer
            buf
          (lambda ()
            (skip-chars-forward (ediff-whitespace))
            (with-syntax-table
                syntax-tbl
                (lambda ()
                  (while-e (> n 1)
                    (funcall fwd-word-fun)
                    (skip-chars-forward (ediff-whitespace))
                    (set! n (- n 1)))
                  (if (and flag (> n 0))
                      (funcall fwd-word-fun))))
            (point)))))

    (define (ediff-same-file-contents f1 f2)
      "Return t if files F1 and F2 have identical contents."
      (if (and (not (file-directory-p f1))
               (not (file-directory-p f2)))
          (if (equal? (file-remote-p f1) (file-remote-p f2))
              (let ((res (apply process-file (ediff-cmp-program) #f #f #f
                                (append (ediff-cmp-options)
                                        (list (expand-file-name
                                               (file-local-name f1))
                                              (expand-file-name
                                               (file-local-name f2)))))))
                (and (number? res) (eq? res 0)))
              ;; Not on the same host.
              (let ((t1 (file-local-copy f1))
                    (t2 (file-local-copy f2)))
                (dynamic-wind
                  (lambda () #f)
                  (lambda () (ediff-same-file-contents (or t1 f1) (or t2 f2)))
                  (lambda ()
                    (and t1 (delete-file t1))
                    (and t2 (delete-file t2))))))))

    (define (ediff-same-contents d1 d2 . rest)
      "Return t if D1 and D2 have the same content."
      (let ((filter-re (and (pair? rest) (car rest))))
        ;; Normalize empty filter RE to nil.
        (if (and filter-re (> (%length filter-re) 0)) #f (set! filter-re #f))
        (message "Comparing `%s' and `%s' modulo `%s'" d1 d2 filter-re)
        (cond
         ((and (file-directory-p d1) (file-directory-p d2))
          (let ((recurse
                 (buffer-local-value (current-buffer)
                                     'ediff-recurse-to-subdirectories #f)))
            (if (not recurse)
                (if (y-or-n-p "Compare subdirectories recursively? ")
                    (set-buffer-local-value! (current-buffer)
                                             'ediff-recurse-to-subdirectories
                                             'yes)
                    (set-buffer-local-value! (current-buffer)
                                             'ediff-recurse-to-subdirectories
                                             'no)))
            (if (eq? (buffer-local-value (current-buffer)
                                         'ediff-recurse-to-subdirectories #f)
                     'yes)
                (let* ((all-entries-1 (directory-files d1 #t filter-re))
                       (all-entries-2 (directory-files d2 #t filter-re))
                       (entries-1 (ediff-delete-all-matches
                                   "^\\.\\.?$" all-entries-1))
                       (entries-2 (ediff-delete-all-matches
                                   "^\\.\\.?$" all-entries-2)))
                  (ediff-same-file-contents-lists
                   entries-1 entries-2 filter-re))
                #f)))
         ((and (file-regular-p d1) (file-regular-p d2))
          (ediff-same-file-contents d1 d2))
         (else #f))))

    (define (ediff-same-file-contents-lists entries-1 entries-2 filter-re)
      (if (and (= (%length entries-1) (%length entries-2))
               (equal? (map file-name-nondirectory entries-1)
                       (map file-name-nondirectory entries-2)))
          (let ((continue #t))
            ;; `and` over the C's nil needs `pair?`: the empty list is
            ;; true in Scheme.
            (while-e (and (pair? entries-1) continue)
              (if (ediff-same-contents (car entries-1) (car entries-2)
                                       filter-re)
                  (begin (set! entries-1 (cdr entries-1))
                         (set! entries-2 (cdr entries-2)))
                  (set! continue #f)))
            (null? entries-1))))

    (define (ediff-delete-all-matches regex file-list-list)
      (let ((result '()) (elt #f))
        (while-e (pair? file-list-list)
          (set! elt (car file-list-list))
          (or (string-match regex (file-name-nondirectory elt))
              (set! result (cons elt result)))
          (set! file-list-list (cdr file-list-list)))
        (reverse result)))

    (set! ediff-set-actual-diff-options
          (lambda ()
      (if (ediff-ignore-case)
          (begin
            (set!ediff-actual-diff-options
             (concat (ediff-diff-options) " " (ediff-ignore-case-option)))
            (set!ediff-actual-diff3-options
             (concat (ediff-diff3-options) " " (ediff-ignore-case-option3))))
          (begin
            (set!ediff-actual-diff-options (ediff-diff-options))
            (set!ediff-actual-diff3-options (ediff-diff3-options))))))

    (define-command (ediff-toggle-ignore-case)
      (interactive '())
      (ediff-barf-if-not-control-buffer)
      (set!ediff-ignore-case (not (ediff-ignore-case)))
      (ediff-set-actual-diff-options)
      (if (ediff-ignore-case)
          (message "Ignoring regions that differ only in case")
          (message "Ignoring case differences turned OFF"))
      (cond ((ediff-merge-job-value)
             (message "Ignoring letter case is too dangerous in merge jobs"))
            ((and (ediff-diff3-job-value)
                  (string=? (ediff-ignore-case-option3) ""))
             (message "Ignoring letter case is not supported by this diff3 program"))
            ((and (not (ediff-3way-job-value))
                  (string=? (ediff-ignore-case-option) ""))
             (message "Ignoring letter case is not supported by this diff program"))
            (else
             (sit-for 1)
             ((*ediff-update-diffs-function*)))))

  ))
