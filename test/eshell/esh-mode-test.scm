;; Tests for `(schemacs eshell esh-mode)': GNU Emacs's `lisp/eshell/esh-mode.el'.
;; Expectations marked Emacs were measured on installed GNU Emacs 31.1
;; (`emacs -Q --batch`), loading `esh-mode`; window-dependent tests use
;; the headless `<test-display>`.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) catch throw)
        (only (oop goops) make)
        (only (schemacs subr)
              with-temp-buffer add-hook remove-hook run-hooks
              error-message-string)
        (only (schemacs fns) mapcar %length)
        (only (schemacs character) kbd)
        (only (schemacs editfns)
              insert point point-min point-max goto-char buffer-string
              buffer-substring buffer-substring-no-properties
              char-after char-before delete-region format
              point-min-marker point-max-marker point-marker)
        (only (schemacs textprop) get-text-property)
        (only (schemacs syntax) char-syntax)
        (only (schemacs buffer)
              current-buffer with-current-buffer buffer-local-value
              set-buffer-local-value! local-variable-p allocate-buffer
              set-buffer erase-buffer *inhibit-read-only*
              major-mode set!buffer-default-directory *kill-buffer-hook*)
        (only (schemacs marker)
              make-marker copy-marker set-marker marker-position markerp)
        (only (schemacs frame)
              new-frame *current-frame* *frame-list* *echo-area-buffer*
              *pre-command-hook* *post-command-hook* frame-selected-window
              set-window-buffer! selected-window window-start)
        (only (schemacs dispnew) current-display)
        (only (schemacs test-display) <test-display>)
        (only (schemacs keymap) lookup-key)
        (only (schemacs keyboard) key-binding *last-read-event*)
        (only (schemacs core syntax-macros) dotimes)
        (only (schemacs command) *last-command-event*)
        (only (schemacs simple) *this-command* yank self-insert-command
              fundamental-mode)

        (only (schemacs buffer) hook-value)
        (only (schemacs eshell esh-module)
              *eshell-modules-list* *eshell-module-loading-messages*)
        (only (schemacs eshell esh-arg)
              eshell-parse-arguments)
        (only (schemacs eshell esh-util)
              eshell-subgroups)
        (only (schemacs eshell esh-cmd)
              eshell-pre-command-hook eshell-post-command-hook)
        (only (schemacs eshell esh-mode)
              eshell-mode eshell-mode-variable set!eshell-mode-variable
              eshell-mode-map eshell-command-map eshell-command-repeat-map
              eshell-mode-syntax-table
              eshell-command-running-string set!eshell-command-running-string
              eshell-last-input-start set!eshell-last-input-start
              eshell-last-input-end set!eshell-last-input-end
              eshell-last-output-start set!eshell-last-output-start
              eshell-last-output-end set!eshell-last-output-end
              eshell-last-output-block-begin set!eshell-last-output-block-begin
              eshell-output-filter-functions eshell-preoutput-filter-functions
              eshell-input-filter-functions eshell-expand-input-functions
              *eshell-kill-on-exit* *eshell-send-direct-to-subprocesses*
              *eshell-scroll-show-maximum-output*
              *eshell-buffer-maximum-lines*
              *eshell-status-in-mode-line*
              *eshell-directory-name*
              *eshell-password-prompt-regexp*
              eshell-password-prompt-max-length
              *eshell-non-interactive-p*
              eshell-command-started eshell-command-finished
              eshell-forward-argument eshell-backward-argument
              eshell-get-old-input eshell-parse-command-input
              eshell-update-markers eshell-reset eshell-begin-on-new-line
              eshell-interactive-print eshell-interactive-filter
              eshell-interactive-output-filter eshell-run-output-filters
              eshell-handle-control-codes eshell-handle-ansi-color
              eshell-beginning-of-input eshell-beginning-of-output
              eshell-end-of-output eshell-delete-output eshell-truncate-buffer
              eshell-clear eshell/clear eshell/clear-scrollback
              eshell-bookmark-name eshell-bookmark-make-record
              eshell-bookmark-jump eshell-kill-buffer-function
              eshell-move-argument eshell-queue-input eshell-send-input
              eshell-push-command-mark eshell-move-argument))

(test-begin "schemacs_eshell_esh_mode")

(define (with-eshell thunk)
  (with-temp-buffer
    (parameterize ((*eshell-modules-list* '())
                   (*eshell-module-loading-messages* #f))
      (eshell-mode))
    (thunk)))

;;------------------------------------------------------------------
;; options, variables and the mode
;;------------------------------------------------------------------

(test-equal "option defaults"
  (list #t #f #t 1024 #t 256 #f)
  (list (*eshell-kill-on-exit*)
        (*eshell-send-direct-to-subprocesses*)
        (*eshell-scroll-show-maximum-output*)
        (*eshell-buffer-maximum-lines*)
        (*eshell-status-in-mode-line*)
        eshell-password-prompt-max-length
        (*eshell-non-interactive-p*)))

(test-assert "eshell-mode initializes its buffer"
  (with-eshell
    (lambda ()
      (and (eq? (major-mode) 'eshell-mode)
           (eshell-mode-variable)
           (string=? (eshell-command-running-string) "--")
           (markerp (eshell-last-input-start))
           (markerp (eshell-last-input-end))
           (markerp (eshell-last-output-start))
           (markerp (eshell-last-output-end))
           (= (eshell-last-output-block-begin) (point-min))
           (local-variable-p 'process-environment (current-buffer))
           (= (buffer-local-value (current-buffer) 'tab-width 0) 8)
           (not (buffer-local-value (current-buffer) 'auto-fill-function #t))))))

(test-equal "eshell-mode-syntax-table matches Emacs 31.1"
  '(#\w #\w #\w #\_ #\_ #\_ #\_ #\space #\space #\> #\> #\( #\) #\( #\) #\( #\))
  (with-eshell
    (lambda ()
      (map (lambda (c) (char-syntax c))
           (string->list "aA0_-.+ \t\n\r()[]{}")))))

(test-equal "modern mode maps bind Emacs's keys"
  (list 'eshell-send-input 'eshell-queue-input 'eshell-command-map
        'eshell-forward-argument 'eshell-backward-argument)
  (with-eshell
    (lambda ()
      (list (key-binding (kbd "RET"))
            (key-binding (kbd "M-RET"))
            (if (memq 'eshell-command-map (key-binding (kbd "C-c")))
                'eshell-command-map #f)
            (key-binding (kbd "C-c C-f"))
            (key-binding (kbd "C-c C-b"))))))

(test-assert "mode-line starts with the running-string item when enabled"
  (with-eshell
    (lambda ()
      (let ((fmt (buffer-local-value (current-buffer) 'mode-line-format)))
        (and (pair? fmt)
             (eq? (cadr fmt) 'eshell-command-running-string))))))

(test-assert "command started/finished update the running string"
  (with-eshell
    (lambda ()
      (eshell-command-started)
      (let ((started (eshell-command-running-string)))
        (eshell-command-finished)
        (and (string=? started "**")
             (string=? (eshell-command-running-string) "--"))))))

(test-assert "mode hooks installed by esh-mode"
  (with-eshell
    (lambda ()
      (and (memq eshell-command-started
                 (hook-value eshell-pre-command-hook))
           (memq eshell-command-finished
                 (hook-value eshell-post-command-hook))
           (memq eshell-kill-buffer-function
                 (hook-value *kill-buffer-hook*))))))

(test-assert "default output filter functions installed"
  (let ((fs (eshell-output-filter-functions)))
    (and (= (%length fs) 4)
         (let loop ((l fs))
           (or (null? l)
               (and (procedure? (car l)) (loop (cdr l))))))))

;;------------------------------------------------------------------
;; argument movement and old input
;;------------------------------------------------------------------

(test-equal "forward/backward-argument positions"
  (list 4 8 5)
  (with-eshell
    (lambda ()
      (insert "foo bar baz")
      (eshell-parse-arguments (point-min) (point-max))
      (goto-char 1)
      (eshell-forward-argument 1)
      (let ((p1 (point)))
        (eshell-forward-argument 1)
        (let ((p2 (point)))
          (eshell-backward-argument 1)
          (list p1 p2 (point)))))))

(test-equal "get-old-input returns the current line"
  "foo bar baz"
  (with-eshell
    (lambda ()
      (insert "foo bar baz")
      (goto-char 4)
      (eshell-get-old-input))))

;;------------------------------------------------------------------
;; command parsing
;;------------------------------------------------------------------

(test-equal "parse-command-input parses a complete command"
  '(eshell-commands
    (progn
     (run-hooks (quote eshell-pre-command-hook))
     (unwind-protect
      (progn
       (eshell-with-copied-handles
        (eshell-do-command (eshell-named-command "echo" (list "hi")))))
      (run-hooks (quote eshell-post-command-hook)))))
  (with-eshell
    (lambda ()
      (insert "echo hi")
      (eshell-parse-command-input (point-min) (point-max)))))

(test-equal "parse-command-input returns nil for incomplete input"
  #f
  (with-eshell
    (lambda ()
      (insert "'unterminated")
      (eshell-parse-command-input (point-min) (point-max)))))

;;------------------------------------------------------------------
;; markers and output
;;------------------------------------------------------------------

(test-equal "update-markers moves the three markers"
  (list 2 4 4)
  (with-eshell
    (lambda ()
      (insert "abcd")
      (goto-char 4)
      (let ((pmark (copy-marker 2)))
        (eshell-update-markers pmark)
        (list (marker-position (eshell-last-input-start))
              (marker-position (eshell-last-input-end))
              (marker-position (eshell-last-output-end)))))))

(test-equal "beginning/end of input and output"
  (list 3 5 7 7)
  (with-eshell
    (lambda ()
      (insert "abcdefg")
      (goto-char 3)
      (set!eshell-last-input-start (point-marker))
      (goto-char 5)
      (set!eshell-last-input-end (point-marker))
      (set!eshell-last-output-start (point-marker))
      (goto-char 7)
      (set!eshell-last-output-end (point-marker))
      (list (marker-position (eshell-beginning-of-input))
            (marker-position (eshell-beginning-of-output))
            (marker-position (eshell-end-of-output))
            (marker-position (eshell-end-of-output))))))

(test-equal "interactive filter inserts at output-end and updates markers"
  (list "hello\nworld\n" 1 13 13 'command-output)
  (let* ((td (make <test-display>))
         (ed (allocate-buffer))
         (fr (new-frame ed 24 80)))
    (parameterize ((current-display td) (*current-frame* fr)
                   (*frame-list* (list fr)) (*echo-area-buffer* #f))
      (set-window-buffer! (frame-selected-window fr) ed)
      (set-buffer ed)
      (parameterize ((*eshell-modules-list* '())
                     (*eshell-module-loading-messages* #f))
        (eshell-mode))
      (set!eshell-last-output-start (point-marker))
      (set!eshell-last-output-end (point-marker))
      (parameterize ((eshell-output-filter-functions '()))
        (eshell-interactive-output-filter (current-buffer)
                                          "hello\nworld\n"))
      (list (buffer-string)
            (marker-position (eshell-last-output-start))
            (marker-position (eshell-last-output-end))
            (eshell-last-output-block-begin)
            (get-text-property 1 'field)))))

(test-equal "control codes are handled as Emacs does"
  (list "XY\n" "abX\n" "abc\nX")
  (with-eshell
    (lambda ()
      (define (run text)
        (erase-buffer)
        (insert text)
        (set!eshell-last-output-block-begin 1)
        (set!eshell-last-output-start (point-min-marker))
        (set!eshell-last-output-end (point-max-marker))
        (eshell-handle-control-codes)
        (buffer-string))
      (list (run "abc\rXY\n")
            (run "abc\bX\n")
            (run "abc\r\nX")))))

(test-equal "truncate-buffer keeps the last configured lines"
  "3\n4\n5\n"
  (with-eshell
    (lambda ()
      (dotimes (i 5) (insert (number->string (+ i 1)) "\n"))
      (set!eshell-last-output-end (point-max-marker))
      (let ((old (*eshell-buffer-maximum-lines*)))
        (parameterize ((*eshell-buffer-maximum-lines* 3))
          (eshell-truncate-buffer))
        (buffer-string)))))

(test-equal "bookmark name and record"
  (list "eshell-bar"
        (list "eshell-bar"
              (cons 'location "/tmp/foo/bar/")
              (cons 'handler 'eshell-bookmark-jump)))
  (with-eshell
    (lambda ()
      (set!buffer-default-directory (current-buffer) "/tmp/foo/bar/")
      (list (eshell-bookmark-name)
            (eshell-bookmark-make-record)))))

(test-end)
