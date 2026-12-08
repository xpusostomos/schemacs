;; Tests for `(schemacs external magit magit-autorevert)': the options,
;; the globalized mode, the repository predicates and the advice that
;; filters `auto-revert-buffers' through
;; `auto-revert-buffer-list-filter'.
;;
;; The repository is a real temporary one made with git, as the other
;; Magit suites do; expectations are Magit 4.7.2's behaviour on it.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs external magit magit-autorevert)
       *auto-revert-buffer-list-filter*
       *magit-auto-revert-tracked-only* *magit-auto-revert-immediately*
       magit-auto-revert-mode magit-auto-revert-mode-variable
       magit-turn-on-auto-revert-mode-if-desired
       magit-auto-revert-repository-buffer-p magit-auto-revert-buffer-p)
 (only (schemacs external magit magit-process) magit-process-git)
 (only (schemacs autorevert)
       auto-revert-mode auto-revert-mode-variable *auto-revert-use-notify*
       *auto-revert-buffer-list* auto-revert-buffers)
 (only (schemacs buffer)
       *current-buffer* allocate-buffer current-buffer
       set!buffer-default-directory with-current-buffer default-directory
       find-buffer-visiting)
 (only (schemacs command) command-record-named)
 (only (schemacs files) find-file-noselect make-temp-file)
 (only (schemacs editfns) buffer-string)
 (only (schemacs callproc) call-process)
 (only (schemacs frame)
       new-frame *current-frame* *frame-list* *echo-area-buffer*
       *default-frame-alist* frame-selected-window set-window-buffer!))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(define %dir (string-append (make-temp-file "magit-autorevert-test" #t) "/"))
(define %outside (string-append (make-temp-file "magit-ar-outside" #t) "/"))

(define (write-file path content)
  (call-with-output-file path (lambda (out) (display content out))))

(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %dir)
  (sh "-c" "init.defaultBranch=main" "init" "-q")
  (write-file (string-append %dir "tracked.txt") "one\n")
  (sh "add" "tracked.txt")
  (sh "-c" "user.email=t@e" "-c" "user.name=T" "commit" "-qm" "one")
  (write-file (string-append %dir "untracked.txt") "u\n")
  (write-file (string-append %outside "outside.txt") "o\n"))

(define %frame-buffer (allocate-buffer))
(define %frame (new-frame %frame-buffer 24 80))

(define (in-dir dir thunk)
  (parameterize ((*current-buffer* (allocate-buffer))
                 (*current-frame* %frame) (*echo-area-buffer* #f)
                 (*frame-list* (list %frame))
                 (*auto-revert-use-notify* #f))
    (set!buffer-default-directory (*current-buffer*) dir)
    (thunk)))

(test-begin "schemacs_external_magit_autorevert")

;;----------------------------------------------------------------------
;; Options and the mode's presence
;;----------------------------------------------------------------------
(test-assert "there is a filter option, default nil"
             (not (*auto-revert-buffer-list-filter*)))
(test-assert "tracked-only is the default"
             (*magit-auto-revert-tracked-only*))
(test-assert "revert-immediately is the default"
             (*magit-auto-revert-immediately*))
(test-assert "the mode is a registered command"
             (command-record-named "magit-auto-revert-mode"))

;;----------------------------------------------------------------------
;; The repository predicates
;;----------------------------------------------------------------------
(in-dir
 %dir
 (lambda ()
   (let ((buf (find-file-noselect (string-append %dir "tracked.txt"))))
     (test-assert "a buffer inside the repository passes"
                  (magit-auto-revert-repository-buffer-p buf))
     (test-assert "the fallback is not consulted when there is a repository"
                  (magit-auto-revert-buffer-p buf))
     (let ((out (find-file-noselect (string-append %outside "outside.txt"))))
       (test-assert "a buffer outside the repository fails"
                    (not (magit-auto-revert-repository-buffer-p out)))
       (test-assert "...and with the t fallback still fails"
                    (not (magit-auto-revert-buffer-p out)))))))

(in-dir
 %outside
 (lambda ()
   ;; `magit-auto-revert-toplevel` is cached for one
   ;; `auto-revert-buffers` cycle; the advice bumps the counter each
   ;; cycle, so a direct predicate call between phases needs one.
   (auto-revert-buffers)
   (let ((buf (find-file-noselect (string-append %outside "outside.txt"))))
     (test-assert "with no repository the fallback is the answer"
                  (not (magit-auto-revert-repository-buffer-p buf)))
     (test-assert "...and t when the caller asks for it"
                  (magit-auto-revert-buffer-p buf)))))

;;----------------------------------------------------------------------
;; Turning the local mode on, tracked-only and the untracked file
;;----------------------------------------------------------------------
(in-dir
 %dir
 (lambda ()
   (let ((buf (find-file-noselect (string-append %dir "untracked.txt"))))
     (with-current-buffer buf
       (magit-turn-on-auto-revert-mode-if-desired)
       (test-assert "an untracked file is not reverted when tracked-only"
                    (not (auto-revert-mode-variable)))
       (parameterize ((*magit-auto-revert-tracked-only* #f))
         (magit-turn-on-auto-revert-mode-if-desired)
         (test-assert "and is when tracked-only is off"
                      (auto-revert-mode-variable)))
       (auto-revert-mode -1)))))

;;----------------------------------------------------------------------
;; The mode command itself
;;----------------------------------------------------------------------
(in-dir
 %dir
 (lambda ()
   (let ((buf (find-file-noselect (string-append %dir "tracked.txt"))))
     (with-current-buffer buf
       (magit-auto-revert-mode 1)
       (test-assert "the global mode's variable is set"
                    (magit-auto-revert-mode-variable))
       (test-assert "and the local mode is on in a repository buffer"
                    (auto-revert-mode-variable))
       (magit-auto-revert-mode -1)
       (test-assert "disabling it clears the variable"
                    (not (magit-auto-revert-mode-variable)))))))

;;----------------------------------------------------------------------
;; The advice: only repository buffers in the filtered list are reverted
;;----------------------------------------------------------------------
(in-dir
 %dir
 (lambda ()
   (let* ((in (find-file-noselect (string-append %dir "tracked.txt")))
          (out (find-file-noselect (string-append %outside "outside.txt"))))
     (with-current-buffer in (auto-revert-mode 1))
     (with-current-buffer out (auto-revert-mode 1))
     (write-file (string-append %dir "tracked.txt") "inside-changed\n")
     (write-file (string-append %outside "outside.txt") "outside-changed\n")
     (with-current-buffer in
       (parameterize ((*auto-revert-buffer-list-filter*
                       magit-auto-revert-repository-buffer-p))
         (auto-revert-buffers)))
     (test-equal "the repository buffer is reverted"
       "inside-changed\n"
       (with-current-buffer in (buffer-string)))
     (test-equal "the buffer outside it is not"
       "o\n"
       (with-current-buffer out (buffer-string)))
     (with-current-buffer in (auto-revert-mode -1))
     (with-current-buffer out (auto-revert-mode -1)))))

(test-end "schemacs_external_magit_autorevert")
