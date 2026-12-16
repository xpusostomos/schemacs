;; Tests for `(schemacs eshell esh-module)': GNU Emacs's
;; `lisp/eshell/esh-module.el'.
;;
;; The module registry is exercised against a real temporary library
;; `(schemacs eshell em-eshtest)' found through `%load-path', the way
;; Emacs's `load' finds `em-eshtest.el' on `load-path'.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) %load-path call-with-output-file string-contains
              raise)
        (only (schemacs eshell esh-module)
              eshell-module-unload-hook *eshell-module-loading-messages*
              *eshell-modules-list* eshell-modules-list
              set!eshell-modules-list
              eshell-module--feature-name eshell-using-module
              eshell-load-modules eshell-initialize-modules
              eshell-unload-modules eshell-unload-extension-modules)
        (only (schemacs eshell esh-util) eshell-subgroups)
        (only (schemacs subr) with-temp-buffer)
        (only (schemacs files) make-temp-file make-directory delete-directory)
        (only (schemacs fileio) expand-file-name)
        (only (schemacs dispnew) noninteractive))

(test-begin "schemacs_eshell_esh_module")

;;------------------------------------------------------------------
;; feature names and module membership
;;------------------------------------------------------------------

(test-equal "extension feature name adds em-"
  "em-alias"
  (eshell-module--feature-name 'eshell-alias))

(test-equal "core feature name adds esh-"
  "esh-basic"
  (eshell-module--feature-name 'eshell-basic 'core))

(test-equal "extension is the default kind"
  "em-cmpl"
  (eshell-module--feature-name 'eshell-cmpl 'extension))

(test-equal "unknown kind signals"
  #t
  (guard (ex (else #t))
    (eshell-module--feature-name 'eshell-alias 'bogus)
    #f))

(test-equal "invalid module name signals"
  #t
  (guard (ex (else #t))
    (eshell-module--feature-name 'bad-module)
    #f))

(test-assert "default modules list has eshell-alias, not eshell-xyz"
  (and (eshell-using-module 'eshell-alias)
       (not (eshell-using-module 'eshell-xyz))))

(test-equal "eshell-modules-list reads a buffer-local override"
  #t
  (with-temp-buffer
    (set!eshell-modules-list '(eshell-xyz))
    (and (eshell-using-module 'eshell-xyz)
         (not (eshell-using-module 'eshell-alias)))))

(test-equal "the global modules list is unchanged after a buffer override"
  #t
  (and (eshell-using-module 'eshell-alias)
       (parameterize ((*eshell-modules-list* '()))
         (not (eshell-using-module 'eshell-alias)))))

;;------------------------------------------------------------------
;; loading, initializing and unloading a real module library
;;------------------------------------------------------------------

(define tmpdir (make-temp-file "eshmod" #t))
(make-directory (expand-file-name "schemacs/eshell" tmpdir) #t)
(let ((port (open-output-file
             (expand-file-name "schemacs/eshell/em-eshtest.scm" tmpdir))))
  (write-string
   "(define-library (schemacs eshell em-eshtest)
      (export eshell-eshtest-load-hook eshell-eshtest-initialize
              eshell-eshtest-log eshell-eshtest-reset-log!)
      (import (scheme base) (only (schemacs custom) define-custom))
      (begin
        (define eshell-eshtest-log '())
        (define (eshell-eshtest-reset-log!)
          (set! eshell-eshtest-log '()))
        (define-custom eshell-eshtest-load-hook '() \"Hook.\"
          :type 'hook :group 'eshell-module)
        (define (eshell-eshtest-initialize)
          (set! eshell-eshtest-log
                (cons 'init eshell-eshtest-log)))
        (set! eshell-eshtest-log (cons 'loaded eshell-eshtest-log))
        (eshell-eshtest-load-hook
         (list (lambda ()
                 (set! eshell-eshtest-log
                       (cons 'hook eshell-eshtest-log)))))))
"
   port)
  (close-port port))

(set! %load-path (cons tmpdir %load-path))

(define (test-module-ref name)
  (module-ref (resolve-module '(schemacs eshell em-eshtest) #f) name))

(define (feature-loaded? feature)
  ((module-ref (resolve-module '(schemacs eshell esh-module) #f)
               '%eshell-feature-loaded?)
   feature))

(test-equal "a module loads once through eshell-load-modules"
  '(loaded)
  (begin
    (eshell-load-modules '(eshell-eshtest))
    (eshell-load-modules '(eshell-eshtest))
    (test-module-ref 'eshell-eshtest-log)))

(test-equal "loading records the feature as loaded"
  #t
  (feature-loaded? 'em-eshtest))

(test-equal "initializing runs the module hook and then initialize"
  '(init hook loaded)
  (begin
    (eshell-initialize-modules '(eshell-eshtest))
    (test-module-ref 'eshell-eshtest-log)))

(test-equal "initialize is not called twice when the hook names it"
  '(init)
  (let ((hook (test-module-ref 'eshell-eshtest-load-hook))
        (init (test-module-ref 'eshell-eshtest-initialize)))
    ((test-module-ref 'eshell-eshtest-reset-log!))
    (hook (list init))
    (eshell-initialize-modules '(eshell-eshtest))
    (test-module-ref 'eshell-eshtest-log)))

(test-equal "unloading marks the feature unloaded without signalling"
  #f
  (begin
    (eshell-unload-modules '(eshell-eshtest))
    (feature-loaded? 'em-eshtest)))

(test-assert "a missing module reports failure without signalling"
  (let ((saved noninteractive))
    (set! noninteractive #t)
    (dynamic-wind
      (lambda () #t)
      (lambda ()
        (eshell-load-modules '(eshell-no-such-module))
        #t)
      (lambda () (set! noninteractive saved)))))

(test-equal "unload-extension-modules over the current groups answers false"
  #f
  (eshell-unload-extension-modules))

(test-assert "eshell-subgroups of eshell-module is a list"
  (or (null? (eshell-subgroups 'eshell-module))
      (pair? (eshell-subgroups 'eshell-module))))

(delete-directory tmpdir #t)

(test-end)
