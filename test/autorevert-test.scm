;; Tests for `(schemacs autorevert)' - the polling path, the
;; notification path, tail mode and the global mode.
;;
;; Every expectation is GNU Emacs 31.1's behaviour for the same file
;; changes. The notification tests drive the inotify drain
;; (`inotify-service!') the front ends run from their waits, and cancel
;; the lockout timer the way `auto-revert--end-lockout' would when it
;; expires - a real timer cannot fire in this process.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (guile) open-file)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs autorevert)
       auto-revert-mode auto-revert-tail-mode global-auto-revert-mode
       auto-revert-mode-variable auto-revert-tail-mode-variable
       global-auto-revert-mode-variable
       *auto-revert-buffer-list* auto-revert-buffers
       auto-revert-notify-watch-descriptor auto-revert-notify-modified-p
       auto-revert--lockout-timer set!auto-revert--lockout-timer
       auto-revert-tail-pos auto-revert-active-p auto-revert--global-mode
       *auto-revert-use-notify* *auto-revert-verbose* inhibit-auto-revert
       set!auto-revert--last-time set!auto-revert-tail-pos
       )
 (only (schemacs inotify) inotify-service!)
 (only (schemacs buffer)
       *current-buffer* allocate-buffer current-buffer erase-buffer
       set!buffer-default-directory with-current-buffer buffer-name
       buffer-file-name set-buffer-modified-p)
 (only (schemacs files) find-file-noselect make-temp-file)
 (only (schemacs editfns) buffer-string insert goto-char point-max)
 (only (schemacs frame)
       new-frame *current-frame* *frame-list* *echo-area-buffer*
       *default-frame-alist* frame-selected-window set-window-buffer!)
 (only (schemacs core timer) cancel-timer timerp))

(define %dir (string-append (make-temp-file "autorevert-test" #t) "/"))
(define %path (string-append %dir "f.txt"))

(define (write-file content)
  (call-with-port (open-file %path "w") (lambda (out) (display content out))))

(define (append-to-file content)
  (call-with-port (open-file %path "a") (lambda (out) (display content out))))

(write-file "one\n")

;; The frame every window walk needs (Emacs always has one; a headless
;; script has to make it, as the suites' harness does).
(define ed (allocate-buffer))
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))
(define frame (new-frame ed 24 80))
(define buf (find-file-noselect %path))

(define (in-buffer thunk)
  (parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
                 (*frame-list* (list frame))
                 (*auto-revert-verbose* #f)
                 (*current-buffer* ed))
    (set-window-buffer! (frame-selected-window frame) buf)
    (with-current-buffer buf (thunk))))

(define (settle-notifications)
  ;; The lockout is Emacs's; in this process no timer fires, so the
  ;; test ends it where `auto-revert--end-lockout' would.
  (when (timerp (auto-revert--lockout-timer))
    (cancel-timer (auto-revert--lockout-timer))
    (set!auto-revert--lockout-timer #f)))

(test-begin "schemacs_autorevert")

;;----------------------------------------------------------------------
;; Auto-Revert Mode, polling
;;----------------------------------------------------------------------
(in-buffer
 (lambda ()
   ;; Polling is the path with no notification watch, which is what
   ;; `auto-revert-use-notify' nil selects.
   (parameterize ((*auto-revert-use-notify* #f))
   (auto-revert-mode 1)
   (test-assert "enabling Auto-Revert Mode sets the buffer's flag"
                (auto-revert-mode-variable))
   (test-assert "and adds the buffer to `auto-revert-buffer-list'"
                (memq (current-buffer) (*auto-revert-buffer-list*)))
   (test-assert "`auto-revert-use-notify' nil gives it no watch"
                (not (auto-revert-notify-watch-descriptor)))
   (write-file "two\n")
   (settle-notifications)
   (auto-revert-buffers)
   (test-equal "a changed file is reverted"
     "two\n" (buffer-string))

   ;; A buffer with unsaved edits is not reverted: the stale test is
   ;; `buffer-stale--default-function', whose first rule is Emacs's
   ;; "a modified buffer is not stale".
   ;; Make the buffer edited first, then change the file underneath it;
   ;; the reverse order would trip the file lock's supersession check
   ;; (as it does in an interactive Emacs) before auto-revert is reached.
   (goto-char (point-max))
   (insert "mine")
   (write-file "three\n")
   (settle-notifications)
   (auto-revert-buffers)
   (test-equal "a modified buffer is not reverted"
     "two\nmine" (buffer-string))
   (erase-buffer)
   (insert "two\n")
   (set-buffer-modified-p #f)
   (write-file "three\n")
   (settle-notifications)
   (auto-revert-buffers)
   (test-equal "and is reverted once it is unmodified again"
     "three\n" (buffer-string))
   (auto-revert-mode -1)
   (test-assert "disabling the mode removes the buffer from the list"
                (not (memq (current-buffer) (*auto-revert-buffer-list*)))))))

;;----------------------------------------------------------------------
;; The notification path, and the lockout between updates
;;----------------------------------------------------------------------
(in-buffer
 (lambda ()
   (auto-revert-mode 1)
   (settle-notifications)
   ;; "It was reverted intervals ago" - the last revert in this test was
   ;; the polling one a moment ago; Emacs would have had a real interval
   ;; since. A fresh stamp makes the first notification act at once.
   (set!auto-revert--last-time 0)
   (write-file "four\n")
   (inotify-service!)
   (test-equal "a notification reverts at once"
     "four\n" (buffer-string))
   (test-assert "and clears the modified notice"
                (not (auto-revert-notify-modified-p)))
   ;; A second change inside the lockout interval is noted but not
   ;; acted upon until the lockout ends.
   (write-file "five\n")
   (inotify-service!)
   (test-equal "a change during the lockout waits"
     "four\n" (buffer-string))
   (test-assert "but is remembered"
                (auto-revert-notify-modified-p))
   (settle-notifications)
   (auto-revert-buffers)
   (test-equal "and is reverted when the lockout ends"
     "five\n" (buffer-string))
   (auto-revert-mode -1)))

;;----------------------------------------------------------------------
;; Auto-Revert Tail Mode
;;----------------------------------------------------------------------
(in-buffer
 (lambda ()
   (parameterize ((*auto-revert-use-notify* #f))
   ;; A visit records the file's size (`auto-revert-find-file-function`
   ;; on `find-file-hook`); this file has grown since it was visited, so
   ;; set the position a fresh visit would have, as Emacs's docstring
   ;; says the mode assumes.
   (set!auto-revert-tail-pos 5)
   (auto-revert-tail-mode 1)
   (settle-notifications)
   (test-assert "tail mode is the buffer's"
                (auto-revert-tail-mode-variable))
   (test-assert "and auto-revert-mode is not (only its mechanism is)"
                (not (auto-revert-mode-variable)))
   (test-equal "the tail position starts at the file's size"
     5 (auto-revert-tail-pos))
   (append-to-file "six\n")
   (auto-revert-buffers)
   (test-equal "the appended text is inserted at the end"
     "five\nsix\n" (buffer-string))
   (test-equal "and the tail position follows"
     9 (auto-revert-tail-pos))
   (auto-revert-tail-mode -1))))

;;----------------------------------------------------------------------
;; Global Auto-Revert Mode
;;----------------------------------------------------------------------
(in-buffer
 (lambda ()
   (global-auto-revert-mode 1)
   (test-assert "global mode adopts a file buffer"
                (auto-revert--global-mode))
   (test-assert "and the buffer is active without a local mode"
                (auto-revert-active-p))
   (global-auto-revert-mode -1)
   (test-assert "disabling it drops the buffer"
                (not (auto-revert--global-mode)))))

;;----------------------------------------------------------------------
;; `inhibit-auto-revert'
;;----------------------------------------------------------------------
(in-buffer
 (lambda ()
   (auto-revert-mode 1)
   (test-assert "auto-revert is active outside the macro"
                (auto-revert-active-p))
   (inhibit-auto-revert
    (test-assert "and inactive inside it"
                 (not (auto-revert-active-p))))
   (test-assert "and active again after it"
                (auto-revert-active-p))
   (auto-revert-mode -1)))

(test-end "schemacs_autorevert")
