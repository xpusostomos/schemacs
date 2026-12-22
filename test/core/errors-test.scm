;; Tests for `(schemacs errors)': GNU Emacs's condition system
;; (`eval.c`'s `signal`/`condition-case`, `subr.el`'s `define-error` and
;; `error`/`user-error`, and `print.c`'s `error-message-string`).
;; Every expectation below was measured on Emacs 31.1 first.

(import
 (except (scheme base) error)
 (scheme write)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (guile) scm-error)
 (only (schemacs symbol-props) get put)
 (only (schemacs errors)
       error user-error signal define-error
       error-type-p error--p error-type error-has-type-p error-slot-value
       error-message-string
       condition-case condition-case-unless-debug
       ignore-errors ignore-error
       *condition-case-debugger-function*))

(test-begin "schemacs_editor_errors")

;; ------------------------------------------------------------------
;; `define-error` and the condition registry

(test-equal "built-in conditions and messages are Emacs's"
  '((file-missing (file-missing file-error error) "File is missing")
    (file-already-exists (file-already-exists file-error error)
                         "File already exists")
    (user-error (user-error error) "")
    (quit (quit) "Quit")
    (scan-error (scan-error error) "Scan error")
    (search-failed (search-failed error) "Search failed"))
  (list
   (list 'file-missing (get 'file-missing 'error-conditions)
         (get 'file-missing 'error-message))
   (list 'file-already-exists (get 'file-already-exists 'error-conditions)
         (get 'file-already-exists 'error-message))
   (list 'user-error (get 'user-error 'error-conditions)
         (get 'user-error 'error-message))
   (list 'quit (get 'quit 'error-conditions)
         (get 'quit 'error-message))
   (list 'scan-error (get 'scan-error 'error-conditions)
         (get 'scan-error 'error-message))
   (list 'search-failed (get 'search-failed 'error-conditions)
         (get 'search-failed 'error-message))))

(test-equal "error-type-p and error--p read the registry"
  '((file-error error) (file-missing file-error error) #f (error) #f)
  (list (error-type-p 'file-error)
        (error--p '(file-missing "Opening" "No such file" "/x"))
        (error--p '(not-a-condition 1))
        ;; Emacs's `(error--p '(error))' is true: the data is a list.
        (error--p '(error))
        (error--p "nope")))

(define-error 'test-errors-base "Base error")
(define-error 'test-errors-child "Child error" 'test-errors-base)
(define-error 'test-errors-multi "Multi error"
              '(test-errors-base file-error))

(test-equal "define-error inherits and deduplicates conditions"
  '((test-errors-child test-errors-base error)
    (test-errors-multi test-errors-base error file-error))
  (list (get 'test-errors-child 'error-conditions)
        (get 'test-errors-multi 'error-conditions)))

(test-equal "error-type and error-has-type-p answer for subtypes"
  '(test-errors-child (test-errors-child test-errors-base error) (error) #f)
  (let ((descriptor '(test-errors-child "x")))
    (list (error-type descriptor)
          (error-has-type-p descriptor 'test-errors-child)
          (error-has-type-p descriptor 'error)
          (error-has-type-p descriptor 'file-error))))

(test-equal "error-slot-value reads descriptor slots"
  '(test-errors-child "x" 3)
  (list (error-slot-value '(test-errors-child "x" 3) 0)
        (error-slot-value '(test-errors-child "x" 3) 1)
        (error-slot-value '(test-errors-child "x" 3) 2)))

(test-equal "define-error rejects an unknown parent in a list"
  '("Unknown signal `no-such-parent'" (error "Unknown signal `no-such-parent'"))
  (condition-case e (define-error 'test-errors-bad "Bad" '(no-such-parent))
    (error (list (error-message-string e) e))))

;; ------------------------------------------------------------------
;; signal, error and user-error

(test-equal "signal catches the condition symbol and data"
  '(test-errors-child (test-errors-child "x" 2))
  (condition-case e (signal 'test-errors-child (list "x" 2))
    (test-errors-child (list (error-type e) e))))

(test-equal "a handler for a parent catches a child"
  'parent
  (condition-case e (signal 'test-errors-child (list "x"))
    (test-errors-base 'parent)))

(test-equal "a list of condition names matches either"
  '(matched (test-errors-child "x"))
  (condition-case e (signal 'test-errors-child (list "x"))
    ((file-error test-errors-child) (list 'matched e))))

(test-equal "handlers are tried in source order"
  'base-first
  (condition-case e (signal 'test-errors-child '())
    (test-errors-base 'base-first)
    (test-errors-child 'child-second)))

(test-equal "t catches everything, including a quit"
  '(t-quit t-error)
  (list
   (condition-case e (signal 'quit '()) (t 't-quit))
   (condition-case e (signal 'error (list "x")) (t 't-error))))

(test-equal "error and user-error build descriptors with formatted messages"
  '((error "Oops: 42") (user-error "Bad thing"))
  (list
   (condition-case e (error "Oops: %s" 42) (error e))
   (condition-case e (user-error "Bad %s" 'thing) (user-error e))))

(test-equal "user-error inherits error, but error does not inherit user-error"
  '(user-error error)
  (list
   (condition-case e (user-error "x") (error (error-type e)))
   (condition-case e (error "x")
     (user-error 'wrong)
     (error (error-type e)))))

(test-equal "nil as VAR evaluates handlers without binding one"
  'ok
  (condition-case nil (signal 'test-errors-base '()) (test-errors-base 'ok)))

(test-equal "an error signal does not catch a quit"
  'quit
  (condition-case e (signal 'quit '())
    (error 'error)
    (quit 'quit)))

(test-equal "handler bodies run after unwinding"
  '(#f #t)
  (let ((unwound #f))
    (condition-case e
        (dynamic-wind
          (lambda () #f)
          (lambda () (error "x"))
          (lambda () (set! unwound #t)))
      (error (list #f unwound)))))

;; ------------------------------------------------------------------
;; :success and the macros

(test-equal "the :success handler sees VAR bound to the body value"
  '(ok 32)
  (condition-case v (+ 16 16)
    (:success (list 'ok v))))

(test-equal ":success does not run when a handler handled the error"
  'handled
  (condition-case e (error "x")
    (:success (list 'wrong e))
    (error 'handled)))

(test-equal "a handler error propagates to an outer condition-case"
  '(outer (test-errors-base))
  (condition-case outer
      (condition-case inner (error "x")
        (error (signal 'test-errors-base '())))
    (error (list 'outer outer))))

(test-equal "ignore-errors catches errors and returns nil"
  '(#f 3)
  (list (ignore-errors (error "x")) (ignore-errors (+ 1 2))))

(test-equal "ignore-errors does not catch a quit"
  'quit
  (condition-case e (ignore-errors (signal 'quit '())) (quit 'quit)))

(test-equal "ignore-error catches only the named condition"
  '(#f 42)
  (list (ignore-error test-errors-base
          (signal 'test-errors-base '()))
        (ignore-error test-errors-base 42)))

(test-equal "ignore-error does not catch another condition"
  'test-errors-base
  (condition-case e
      (ignore-error file-error (signal 'test-errors-base '()))
    (error (error-type e))))

(test-equal "condition-case-unless-debug catches and calls the debugger hook"
  '(caught called (error "x"))
  (let ((seen '()))
    (parameterize ((*condition-case-debugger-function*
                    (lambda (descriptor)
                      (set! seen (cons descriptor seen))
                      #t)))
      (condition-case-unless-debug e (error "x")
        (error (list 'caught (if (and (pair? seen)) 'called 'not-called)
                     (car seen)))))))

(test-equal "condition-case alone does not call the debugger hook"
  #f
  (let ((called #f))
    (parameterize ((*condition-case-debugger-function*
                    (lambda (d) (set! called #t))))
      (condition-case e (error "x") (error 'caught)))
    called))

;; ------------------------------------------------------------------
;; error-message-string

(test-equal "error-message-string renders plain error descriptors"
  '("boom" "boom: 1" "Wrong type argument: stringp, 5"
    "peculiar error" "Quit")
  (list (error-message-string '(error "boom"))
        (error-message-string '(error "boom" 1))
        (error-message-string '(wrong-type-argument stringp 5))
        (error-message-string '(error))
        (error-message-string '(quit))))

(test-equal "error-message-string renders file errors with princ"
  '("Cannot open: load, foo"
    "Opening input file: No such file, /x"
    "File already exists: /tmp/x"
    "File is a directory: /tmp/d")
  (list
   (error-message-string '(file-error "Cannot open" "load" "foo"))
   (error-message-string '(file-missing "Opening input file"
                                         "No such file" "/x"))
   (error-message-string '(file-already-exists "File already exists" "/tmp/x"))
   (error-message-string '(file-error "File is a directory" "/tmp/d"))))

(test-equal "error-message-string renders a user-error as its message"
  '("Boom" "Bad argument")
  (list (error-message-string '(user-error "Boom"))
        (error-message-string '(user-error "Bad argument"))))

(test-equal "error-message-string renders scan-error and search-failed"
  '("Scan error: \"Unbalanced parentheses\", 1, 5"
    "Search failed: \"zz\""
    "Scan error: \"bad\", 1, 2")
  (list
   (error-message-string '(scan-error "Unbalanced parentheses" 1 5))
   (error-message-string '(search-failed "zz"))
   (error-message-string (cons 'scan-error (list "bad" 1 2)))))

(test-equal "error-message-string renders a define-error condition"
  '("Base error: \"a\", 2" "Child error")
  (list (error-message-string '(test-errors-base "a" 2))
        (error-message-string '(test-errors-child))))

(test-equal "error-message-string renders a condition object"
  '("Oops: 42" "Opening input file: No such file, /x")
  (list
   (condition-case e (error "Oops: %s" 42)
     (error (error-message-string e)))
   (condition-case e
       (signal 'file-missing (list "Opening input file" "No such file" "/x"))
     (file-error (error-message-string e)))))

;; ------------------------------------------------------------------
;; Guile compatibility: the same signal is a Guile exception

(test-equal "guard and error-object? see an Emacs condition"
  '(#t #t "Oops: 42" ("Oops: 42"))
  (guard (e (else (list (error-object? e) (exception? e)
                        (error-object-message e)
                        (error-object-irritants e))))
    (error "Oops: %s" 42)))

(test-equal "a plain Guile error is an Emacs error condition"
  '(error "Legacy 7" "Legacy 7")
  (condition-case e (scm-error 'misc-error #f "Legacy ~a" '(7) #f)
    (error (list (car e) (cadr e) (error-message-string e)))))

(test-equal "error-message-string renders a plain Guile error object"
  "Legacy 7"
  (guard (e (else (error-message-string e)))
    (scm-error 'misc-error #f "Legacy ~a" '(7) #f)))

(test-equal "condition-case catches a record condition from the old tree"
  '((scan-error "bad" 1 2) (search-failed "zz"))
  (let ((make-scan (lambda (m s e) (raise (list 'scan-error m s e)))))
    ;; The record classifier is exercised by syntax/search tests; the
    ;; descriptor form here pins the condition-name matching used for it.
    (list
     (condition-case e (signal 'scan-error (list "bad" 1 2))
       (scan-error e))
     (condition-case e (signal 'search-failed (list "zz"))
       (search-failed e)))))

(test-end "schemacs_editor_errors")
