;; Tests for `(schemacs textmodes string-edit)': GNU Emacs's
;; `lisp/textmodes/string-edit.el'.  These exercise the real commands in
;; a `<test-display>' frame; expectations were measured on Emacs 31.1
;; where they are pure values (buffer contents, properties, the keys).

(import
 (scheme base)
 (scheme write)
 (only (guile) setvbuf)
 (only (oop goops) make)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs dispnew) current-display)
 (only (schemacs test-display) <test-display> set!test-display-script)
 (only (schemacs frame)
       *current-frame* *current-buffer* *echo-area-buffer* *frame-list*
       *default-frame-alist* new-frame frame-selected-window
       set-window-buffer!)
 (only (schemacs keyboard) *unread-command-events*)
 (only (schemacs buffer)
       get-buffer get-buffer-create current-buffer with-current-buffer
       major-mode buffer-modified-p buffer-local-value)
 (only (schemacs editfns) point point-min point-max goto-char insert
       buffer-substring buffer-string save-excursion)
 (only (schemacs textprop) get-text-property)
 (only (schemacs core text-property-search) text-property-search-forward)
 (only (schemacs keymap) lookup-key)
 (only (schemacs character) kbd)
 (only (schemacs fns) string-search)
 (only (schemacs errors) error-message-string)
 (only (schemacs textmodes text-mode) text-mode)
 (only (schemacs transient) transient-read-string-from-buffer)
 (only (schemacs textmodes string-edit)
       string-edit read-string-from-buffer string-edit-done
       string-edit-abort string-edit-minor-mode string-edit-mode
       string-edit-minor-mode-map string-edit-minor-mode-variable
       string-edit-mode-map string-edit-mode-hook))

(setvbuf (current-output-port) 'none)

(define *test-display* (make <test-display>))
(current-display *test-display*)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))

(define %counter 0)
(define (fresh-frame)
  (set! %counter (+ %counter 1))
  (let* ((b (get-buffer-create (string-append "string-edit-test-"
                                              (number->string %counter))))
         (f (new-frame b 24 80)))
    (set-window-buffer! (frame-selected-window f) b)
    f))

(define (in-frame f thunk)
  (parameterize ((*current-frame* f)
                 (*current-buffer* #f)
                 (*echo-area-buffer* #f)
                 (*frame-list* (list f))
                 (*unread-command-events* '()))
    (thunk)))

(test-begin "schemacs_textmodes_string_edit")

;; ------------------------------------------------------------------
;; `string-edit': the buffer, the prompt properties, the mode and the keys
;; ------------------------------------------------------------------

(let* ((f (fresh-frame))
       (b #f)
       (seen-p #f))
  (in-frame
   f
   (lambda ()
     (string-edit "Prompt: " "abc" (lambda (s) (set! seen-p s)))
     (set! b (get-buffer "*edit string*"))
     (test-assert "string-edit creates the *edit string* buffer" b)
     (with-current-buffer b
       (test-equal "the buffer starts with the prompt"
         "Prompt: " (buffer-substring 1 9))
       (test-equal "the prompt has its face"
         'string-edit-prompt (get-text-property 1 'face b))
       (test-equal "the prompt is read-only"
         #t (get-text-property 1 'read-only b))
       (test-equal "the prompt is intangible"
         #t (get-text-property 1 'intangible b))
       (test-equal "the prompt carries the string-edit--prompt marker"
         #t (get-text-property 1 'string-edit--prompt b))
       (let ((p (point)))
         (goto-char (point-min))
         (text-property-search-forward 'string-edit--prompt)
         (test-equal "point starts at the string, after the help text"
           p (point))
         (test-equal "the editable string follows the prompt"
           "abc" (buffer-substring (point) (point-max))))
       (test-equal "string-edit-mode is the major mode"
         'string-edit-mode (major-mode))
       (test-assert "string-edit-minor-mode is enabled"
         (string-edit-minor-mode-variable))
       (test-equal "the buffer is unmodified"
         #f (buffer-modified-p (current-buffer)))
       (test-equal "C-c C-c is bound to string-edit-done"
         #t (procedure? (lookup-key string-edit-minor-mode-map
                                    (kbd "C-c C-c"))))
       (test-equal "C-c C-k is bound to string-edit-abort"
         #t (procedure? (lookup-key string-edit-minor-mode-map
                                    (kbd "C-c C-k"))))
       ;; The help message names the keys through substitute-command-keys.
       (let ((h (buffer-local-value b 'header-line-format #f)))
         (test-assert "header-line-format names C-c C-c"
           (and (string? h) (string-search "C-c C-c" h)))
         (test-assert "header-line-format names C-c C-k"
           (and (string? h) (string-search "C-c C-k" h))))
       ;; Finish: the callback gets the editable text.
       (goto-char (point-min))
       (text-property-search-forward 'string-edit--prompt)
       (insert "XY")
       (string-edit-done)
       (test-equal "string-edit-done calls the success callback"
         "XYabc" seen-p))))
  (test-equal "the edit buffer is killed on done"
    #f (get-buffer "*edit string*")))

;; Without a prompt the whole buffer is the string and point starts at 1.
(let* ((f (fresh-frame))
       (got #f))
  (in-frame
   f
   (lambda ()
     (string-edit #f "abc" (lambda (s) (set! got s)))
     (let ((b (get-buffer "*edit string*")))
       (with-current-buffer b
         (test-equal "without a prompt the buffer is the string"
           "abc" (buffer-string))
         (test-equal "point starts at position 1" 1 (point))
         (string-edit-done))
       (test-equal "the callback receives the string" "abc" got)))))

;; A `:read' function transforms the edited string before the callback.
(let* ((f (fresh-frame))
       (got #f)
       (saw #f))
  (in-frame
   f
   (lambda ()
     (string-edit "P" "abc"
                  (lambda (s) (set! got s))
                  ':read (lambda (s) (set! saw s) (string-append s "!")))
     (with-current-buffer (get-buffer "*edit string*")
       (string-edit-done))
     (test-equal "read gets the string" "abc" saw)
     (test-equal "read's result goes to the callback" "abc!" got))))

;; `:major-mode-sym' installs that mode; string-edit-minor-mode is on.
(let* ((f (fresh-frame)))
  (in-frame
   f
   (lambda ()
     (string-edit "P" "abc" (lambda (s) #f)
                  ':major-mode-sym text-mode)
     (with-current-buffer (get-buffer "*edit string*")
       (test-equal "a custom major mode is installed" 'text-mode (major-mode))
       (test-assert "the minor mode is enabled in it"
         (string-edit-minor-mode-variable))
       (string-edit-done)))))

;; Abort calls the abort callback and kills the buffer; the success one is not called.
(let* ((f (fresh-frame))
       (success #f)
       (aborted #f))
  (in-frame
   f
   (lambda ()
     (string-edit "P" "abc"
                  (lambda (s) (set! success s))
                  ':abort-callback (lambda () (set! aborted #t)))
     (with-current-buffer (get-buffer "*edit string*")
       (string-edit-abort))
     (test-equal "string-edit-abort calls the abort callback" #t aborted)
     (test-equal "and not the success callback" #f success)
     (test-equal "abort kills the edit buffer" #f (get-buffer "*edit string*")))))

;; ------------------------------------------------------------------
;; `read-string-from-buffer': a recursive edit, driven with real keys
;; ------------------------------------------------------------------

(let* ((f (fresh-frame))
       (result #f))
  (in-frame
   f
   (lambda ()
     (set!test-display-script *test-display* (list 88 89 3 3)) ; X Y C-c C-c
     (set! result (read-string-from-buffer "P" "abc"))
     (test-equal "typing and C-c C-c returns the edited string"
       "XYabc" result)
     (test-equal "the buffer is gone after the recursive edit"
       #f (get-buffer "*edit string*")))))

(let* ((f (fresh-frame))
       (message #f))
  (in-frame
   f
   (lambda ()
     (set!test-display-script *test-display* (list 3 11)) ; C-c C-k
     (set! message
           (guard (e (#t (error-message-string e)))
             (read-string-from-buffer "P" "abc")
             #f))
     (test-equal "C-c C-k aborts the recursive edit with Aborted edit"
       "Aborted edit" message)
     (test-equal "the buffer is killed after abort"
       #f (get-buffer "*edit string*")))))

;; ------------------------------------------------------------------
;; `transient-read-string-from-buffer' is the Magit/transient entry
;; (transient.el:4041): its callback sets VALUE and exits the recursive
;; edit, and its abort callback is bare `exit-recursive-edit' - so an
;; abort returns the old value rather than signalling.
;; ------------------------------------------------------------------

(let* ((f (fresh-frame))
       (result #f))
  (in-frame
   f
   (lambda ()
     (set!test-display-script *test-display* (list 88 3 3)) ; X C-c C-c
     (set! result (transient-read-string-from-buffer "P" "abc" 'history))
     (test-equal "transient-read-string-from-buffer returns the edited value"
       "Xabc" result))))

(let* ((f (fresh-frame))
       (result #f))
  (in-frame
   f
   (lambda ()
     (set!test-display-script *test-display* (list 3 11)) ; C-c C-k
     (set! result (transient-read-string-from-buffer "P" "abc" 'history))
     (test-equal "its abort returns the old value, as its callback does"
       "abc" result))))

(test-end "schemacs_textmodes_string_edit")
