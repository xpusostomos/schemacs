;; Tests for `(schemacs external magit magit)': the dispatch and run
;; menus, the global key bindings, the font-lock data, `magit-version'
;; and the startup asserts.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 first.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) parameterize)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs editfns) buffer-string message)
 (only (schemacs buffer) *current-buffer* current-buffer allocate-buffer)
 (only (schemacs subr) with-temp-buffer)
 (only (schemacs data) stringp)
 (only (schemacs fns) plist-get)
 (only (schemacs keymap) lookup-key define-key current-global-map)
 (only (schemacs character) kbd)
 (only (schemacs search) string-match)
 (only (schemacs env) getenv setenv)
 (only (schemacs transient) transient--get-children)
 ;; imported for its load-time installation of the process seams
 (only (schemacs external magit magit-process) magit-process-buffer)
 (only (schemacs external magit magit)
       *magit-define-global-key-bindings*
       magit-maybe-define-global-key-bindings magit-dispatch magit-run
       magit-font-lock-keywords magit-version magit-version-value
       set!magit-version-value magit-startup-asserts))

(define (description v)
  (let ((d (plist-get (vector-ref v 1) ':description)))
    (cond ((string? d) d)
          ((procedure? d) 'fn)
          ((not d) #f)
          (else d))))

(define (column-suffixes col)
  (map (lambda (c)
         (list (plist-get (cdr c) ':key)
               (plist-get (cdr c) ':command)))
       (vector-ref col 2)))

(test-begin "schemacs_external_magit_magit")

(parameterize ((*current-buffer* (allocate-buffer)))
  ;;--------------------------------------------------------------
  ;; Dispatch Menu
  ;;--------------------------------------------------------------
  (test-equal "the dispatch prefix's three groups"
    '("Transient and dwim commands" "Applying changes" "Essential commands")
    (map description (transient--get-children 'magit-dispatch)))

  (test-equal "the first dispatch column's keys"
    '(("A" magit-cherry-pick) ("b" magit-branch) ("B" magit-bisect)
      ("c" magit-commit) ("C" magit-clone) ("d" magit-diff)
      ("D" magit-diff-refresh) ("e" magit-ediff-dwim) ("E" magit-ediff)
      ("f" magit-fetch) ("F" magit-pull) ("h" magit-info)
      ("H" magit-describe-section))
    (column-suffixes (car (vector-ref (car (transient--get-children
                                            'magit-dispatch))
                                      2))))

  ;;--------------------------------------------------------------
  ;; Git Menu
  ;;--------------------------------------------------------------
  (test-equal "the run prefix is one unnamed column of three groups"
    '(#f "Run git subcommand" "Run shell command" "Launch")
    (cons (description (car (transient--get-children 'magit-run)))
          (map description
               (vector-ref (car (transient--get-children 'magit-run)) 2))))

  (test-equal "the launch group's keys"
    '(("k" magit-run-gitk) ("a" magit-run-gitk-all)
      ("b" magit-run-gitk-branches) ("g" magit-run-git-gui)
      ("m" magit-git-mergetool))
    (let* ((groups (vector-ref (car (transient--get-children 'magit-run)) 2))
           (launch (caddr groups)))
      (column-suffixes launch)))

  ;;--------------------------------------------------------------
  ;; Global bindings
  ;;--------------------------------------------------------------
  (test-equal "the default set is `default'"
    'default
    (*magit-define-global-key-bindings*))

  (test-equal "forcing the bindings defines the default keys"
    '(magit-status magit-dispatch magit-file-dispatch)
    (begin
      (magit-maybe-define-global-key-bindings #t)
      (let ((map (current-global-map)))
        (let ((answers (list (lookup-key map (kbd "C-x g"))
                             (lookup-key map (kbd "C-x M-g"))
                             (lookup-key map (kbd "C-c M-g")))))
          (define-key map (kbd "C-x g") #f)
          (define-key map (kbd "C-x M-g") #f)
          (define-key map (kbd "C-c M-g") #f)
          answers))))

  ;;--------------------------------------------------------------
  ;; Font-lock data
  ;;--------------------------------------------------------------
  (test-equal "the font-lock keywords are the C's two entries"
    2
    (length magit-font-lock-keywords))

  (test-equal "the second entry highlights the inserted-section functions"
    #t
    (let ((entry (cadr magit-font-lock-keywords)))
      (and (string-match (car entry) "(magit-with-toplevel x)")
           (= (cdr entry) 1)
           #t)))

  ;;--------------------------------------------------------------
  ;; Version
  ;;--------------------------------------------------------------
  (test-equal "an unset version is Emacs's `error"
    'error
    (magit-version #f #f #t))

  (test-equal "a set version is answered"
    "1.2.3"
    (begin
      (set!magit-version-value "1.2.3")
      (let ((answer (magit-version #f #f #t)))
        (set!magit-version-value 'undefined)
        answer)))

  (test-equal "printing the version writes the summary"
    #t
    (begin
      (set!magit-version-value "1.2.3")
      (let ((text (with-temp-buffer
                    (magit-version #t #f #t)
                    (buffer-string))))
        (set!magit-version-value 'undefined)
        (and (stringp text)
             (= 0 (string-match "Magit 1.2.3, Transient" text))
             #t))))

  ;;--------------------------------------------------------------
  ;; Startup asserts
  ;;--------------------------------------------------------------
  (test-equal "GIT_DIR is unset"
    #f
    (begin
      (setenv "GIT_DIR" "/tmp/nowhere")
      (magit-startup-asserts)
      (getenv "GIT_DIR"))))

(test-end "schemacs_external_magit_magit")
