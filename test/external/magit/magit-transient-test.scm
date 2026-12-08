;; Tests for `(schemacs external magit magit-transient)' - the
;; Magit-specific transient classes and their methods.
;;
;; Every expectation was measured on Emacs 31.1 with Magit 4.7.2 (and
;; transient's built-in copy) on the same repository first. The root
;; commit is by "T <t@e>" so `magit-list-people' has a known answer.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs external magit magit-transient)
       magit--git-variable:boolean magit--git-variable magit-list-people
       magit--git-variable-list-choices)
 (only (schemacs transient)
       transient-init-scope transient-init-value transient-format-description
       transient-format-value transient-infix-set)
 (only (schemacs external magit magit-git) magit-get)
 (only (schemacs external magit magit-mode) *magit-save-repository-buffers*)
 (only (schemacs core eieio) make-instance oref)
 (only (schemacs callproc) call-process)
 (only (schemacs files) make-temp-file)
 (only (schemacs buffer)
       allocate-buffer *current-buffer* set!buffer-default-directory)
 (only (schemacs fns) substring-no-properties)
 (only (schemacs textprop) get-text-property))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(define %repo (string-append (make-temp-file "magit-transient-test" #t) "/"))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "-c" "init.defaultBranch=main" "init" "-q")
  (call-with-output-file (string-append %repo "f.txt")
    (lambda (out) (display "x\n" out)))
  (sh "config" "user.email" "t@e")
  (sh "config" "user.name" "T")
  (sh "add" "f.txt")
  (sh "commit" "-qm" "one"))

(define (in-repo thunk)
  (parameterize ((*current-buffer* (allocate-buffer))
                 (*magit-save-repository-buffers* #f))
    (set!buffer-default-directory (*current-buffer*) %repo)
    (thunk)))

(define (plain s) (substring-no-properties s))

(test-begin "schemacs_external_magit_transient")

;;----------------------------------------------------------------------
;; A boolean git variable, as Emacs answers for one with no value yet:
;; (local nil "branch.main.remote" "[true|false]").
;;----------------------------------------------------------------------
(let ((obj (make-instance 'magit--git-variable:boolean
                          ':variable "branch.%s.remote"
                          ':scope (lambda (o) "main"))))
  (test-assert "the class has a boolean subclass"
               (equal? (oref obj choices) '("true" "false")))
  (in-repo
   (lambda ()
     (transient-init-scope obj)
     (transient-init-value obj)
     (test-equal "the scope is filled from the slot" "main"
                 (oref obj scope))
     (test-equal "the variable name is the formatted one"
                 "branch.main.remote" (oref obj variable))
     (test-equal "an unset local variable is located locally"
                 'local (oref obj location))
     (test-equal "and has no value" #f (oref obj value))
     (test-equal "the description is the variable name"
                 "branch.main.remote"
                 (transient-format-description obj))
     (test-equal "the value is drawn as the choices"
                 "[true|false]" (plain (transient-format-value obj)))
     (test-equal "the brackets are inactive"
                 'transient-inactive-value
                 (get-text-property 0 'face (transient-format-value obj)))
     (test-equal "the choices are the class's two"
                 '("true" "false")
                 (map plain (cdr (magit--git-variable-list-choices obj))))
     (test-equal "with no fallback"
                 #f (car (magit--git-variable-list-choices obj)))
     ;; Set, then check what Git stored and what the value now reads.
     (transient-infix-set obj "true")
     (test-equal "setting writes the local configuration"
                 "true" (magit-get "branch.main.remote"))
     (test-equal "and the object's value is the new one"
                 "true" (oref obj value))
     (test-equal "the current choice is no longer inactive"
                 'transient-value
                 (get-text-property 1 'face (transient-format-value obj)))
     ;; Unset.
     (transient-infix-set obj #f)
     (test-equal "unsetting removes the configuration"
                 #f (magit-get "branch.main.remote")))))

;;----------------------------------------------------------------------
;; The readers
;;----------------------------------------------------------------------
(in-repo
 (lambda ()
   (test-equal "the people list is the shortlog of the branches"
     '(("T <t@e>")) (magit-list-people))))

;;----------------------------------------------------------------------
;; The base class's description rule
;;----------------------------------------------------------------------
(let ((obj (make-instance 'magit--git-variable
                          ':variable "user.name")))
  (in-repo
   (lambda ()
     (transient-init-scope obj)
     (transient-init-value obj)
     (test-equal "a plain variable reads the repository's value"
                 "T" (oref obj value))
     (test-equal "and draws it as its value"
                 "T" (plain (transient-format-value obj))))))

(test-end "schemacs_external_magit_transient")
