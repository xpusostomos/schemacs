;; Tests for `(schemacs external magit magit-ediff)': the Ediff prefix's
;; four groups and their keys, the commands' registration, the two
;; option defaults, and `magit-ediff--find-file`'s indirect-buffer option.
;;
;; The layout facts are pinned from Magit 4.7.2's `magit-ediff.el:117'-
;; `:131' (the four `[...]` groups, read top-left to bottom-right). The
;; option defaults are the C's.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (schemacs external magit magit-ediff)
 (only (schemacs transient) transient--get-children)
 (only (schemacs core eieio) oref)
 (only (schemacs command) command-record-named)
 (only (schemacs subr) error-message-string)
 (only (schemacs fns) %length)
 (only (guile) call-with-output-file)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       set!buffer-default-directory buffer-base-buffer buffer-name)
 (only (schemacs files) make-temp-file)
 (only (schemacs callproc) call-process)
 (only (schemacs external magit magit-git)
       *magit-process-git-function* magit--git-executable
       magit-process-git-arguments))

(test-begin "schemacs_external_magit_ediff")

(define (plist-ref lst key)
  (cond ((not (pair? lst)) #f)
        ((eq? (car lst) key) (cadr lst))
        (else (plist-ref (cddr lst) key))))

(define (group-keys column)
  ;; One column's suffix keys: the layout data's third element is the
  ;; list of `(transient-suffix :key "E" ...)' specs.
  (map (lambda (suffix) (plist-ref (cdr suffix) ':key))
       (vector-ref column 2)))

(define %columns (vector-ref (car (transient--get-children 'magit-ediff)) 2))

(test-equal "the Ediff prefix has its four columns"
  4
  (%length %columns))

(test-equal "the four groups' keys are the C's"
  '(("E" "s") ("m" "M" "t") ("u" "i" "w") ("c" "r" "z"))
  (map group-keys %columns))

;; Every command the prefix and the file define is registered.
(test-equal "the Ediff commands are registered"
  '(#t #t #t #t #t #t #t #t #t #t)
  (map (lambda (name)
         (and (command-record-named name) #t))
       '("magit-ediff" "magit-ediff-dwim" "magit-ediff-stage"
         "magit-ediff-resolve-rest" "magit-ediff-resolve-all"
         "magit-ediff-compare" "magit-ediff-show-staged"
         "magit-ediff-show-unstaged" "magit-ediff-show-working-tree"
         "magit-ediff-show-commit")))

;; The two defaults that name procedures defined later in the file.
(test-equal "the quit hook holds the restore function"
  1
  (%length (*magit-ediff-quit-hook*)))

(test-assert "the dwim resolve function is resolve-rest"
  (eq? (*magit-ediff-dwim-resolve-function*) magit-ediff-resolve-rest))

;; The indirect-buffer option is a plain variable, default false, and
;; its arm makes a cloned indirect buffer.
(test-assert "the indirect-buffer option defaults off"
  (not magit-ediff-use-indirect-buffers))

(define %repo (string-append (make-temp-file "magit-ediff-test" #t) "/"))
(define (sh . args)
  (apply call-process "git" #f #f #f args))
(define (test-process-git destination . args)
  (apply call-process (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "-c" "init.defaultBranch=main" "init" "-q")
  (call-with-output-file (string-append %repo "ef.txt")
    (lambda (out) (display "hello\n" out)))
  (parameterize ((*magit-process-git-function* test-process-git))
    (test-equal "magit-ediff finds the worktree file directly by default"
      '(#t #f)
      (let ((b (magit-ediff--find-file "{worktree}" "ef.txt")))
        (list (and (string? (buffer-name b)) #t)
              (buffer-base-buffer b))))
    (dynamic-wind
      (lambda () #f)
      (lambda ()
        (set! magit-ediff-use-indirect-buffers #t)
        (test-equal "with indirect buffers the worktree file is a cloned indirect buffer"
          '(#t #t)
          (let* ((orig (magit-ediff--find-file "{worktree}" "ef.txt"))
                 (b (magit-ediff--find-file "{worktree}" "ef.txt")))
            ;; First call with option on already returns the indirect;
            ;; the second base is what it is indirect to.
            (list (and (buffer-base-buffer b) #t)
                  (string? (buffer-name b)))))
        (test-equal "the indirect buffer's base is the file's buffer"
          #t
          (let ((ind (magit-ediff--find-file "{worktree}" "ef.txt")))
            (and (buffer-base-buffer ind)
                 (not (buffer-base-buffer (buffer-base-buffer ind)))
                 #t))))
      (lambda () (set! magit-ediff-use-indirect-buffers #f)))))

(test-end "schemacs_external_magit_ediff")
