;; Tests for `(schemacs windmove)` - GNU Emacs's `lisp/windmove.el`:
;; the directional selection commands, wrap-around and window creation,
;; the display override, deletion and state swapping, and the keybinding
;; installers.
;;
;; The frames are `<test-display>` frames; the layouts are built with
;; `split-window-right`/`-below`, and the assertions are about which
;; window is selected and which buffer it shows.
;;----------------------------------------------------------------------

(import
 (scheme base)
 (scheme write)
 (only (oop goops) make)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (guile) setvbuf)
 (only (schemacs dispnew) current-display)
 (only (schemacs test-display) <test-display>)
 (only (schemacs frame)
       *current-frame* *current-buffer* *default-frame-alist* new-frame
       frame-selected-window
       selected-window window-list window-buffer set-window-buffer!
       select-window)
 (only (schemacs buffer) get-buffer-create)
 (only (schemacs editfns) point)
 (only (schemacs subr) error-message-string)
 (only (schemacs window)
       split-window-right split-window-below switch-to-buffer)
 (only (schemacs command) command-record-named)
 (only (schemacs cus-edit) customize-set-variable)
 (only (schemacs simple) *this-command* *last-command*)
 (only (schemacs keymap) lookup-key)
 (only (schemacs character) kbd)
 (only (schemacs windmove)
       *windmove-wrap-around* *windmove-create-window*
       windmove-left windmove-right windmove-up windmove-down
       windmove-find-other-window
       windmove-display-right
       windmove-delete-right
       windmove-swap-states-right
       windmove-default-keybindings windmove-delete-default-keybindings
       windmove-swap-states-default-keybindings
       *windmove-default-keybindings* *windmove-delete-default-keybindings*
       *windmove-swap-states-default-keybindings*
       windmove-mode-map
       windmove-coord-add windmove-constrain-to-range
       windmove-constrain-around-range windmove-reference-loc))

(setvbuf (current-output-port) 'none)

(define *test-display* (make <test-display>))
(current-display *test-display*)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))

(define (frame-with name)
  (new-frame (get-buffer-create name) 24 80))

(define (in-frame frame thunk)
  (parameterize ((*current-frame* frame)
                 (*current-buffer* #f)
                 (*this-command* #f)
                 (*last-command* #f))
    (thunk)))

(test-begin "schemacs_windmove")

;;----------------------------------------------------------------------
;; `windmove-{left,right,up,down}`
;;----------------------------------------------------------------------

(test-equal '(#t #t #t)
  (in-frame
   (frame-with "wmr")
   (lambda ()
     (let* ((frame (*current-frame*))
            (left (frame-selected-window frame))
            (right (split-window-right #f left)))
       (select-window left)
       (windmove-right)
       (let ((there (eq? (selected-window) right)))
         (windmove-left)
         (list there
               (eq? (selected-window) left)
               (eq? (window-buffer (selected-window))
                    (get-buffer-create "wmr"))))))))

(test-equal '(#t #t)
  (in-frame
   (frame-with "wmu")
   (lambda ()
     (let* ((frame (*current-frame*))
            (top (frame-selected-window frame))
            (bottom (split-window-below #f top)))
       (select-window top)
       (windmove-down)
       (let ((down (eq? (selected-window) bottom)))
         (windmove-up)
         (list down (eq? (selected-window) top)))))))

(test-equal "No window left from selected window"
  (in-frame
   (frame-with "wmerr")
   (lambda ()
     (split-window-right #f (frame-selected-window (*current-frame*)))
     (select-window (frame-selected-window (*current-frame*)))
     (guard (e (else (error-message-string e)))
       (windmove-left)
       #f))))

;;----------------------------------------------------------------------
;; Wrap-around (`windmove-wrap-around`)
;;----------------------------------------------------------------------

(test-equal '(#t #t)
  (in-frame
   (frame-with "wmwrap")
   (lambda ()
     (let* ((frame (*current-frame*))
            (left (frame-selected-window frame))
            (right (split-window-right #f left)))
       (parameterize ((*windmove-wrap-around* #t))
         (select-window right)
         (windmove-right)
         (let ((wrapped (eq? (selected-window) left)))
           (windmove-left)
           (list wrapped (eq? (selected-window) right))))))))

;;----------------------------------------------------------------------
;; The ARG is `windmove-find-other-window`'s second parameter
;;----------------------------------------------------------------------

;; `(windmove-find-other-window DIR &optional ARG WINDOW)` - ARG before
;; WINDOW (`windmove.el:362`). Read the other way round, a numeric ARG
;; is taken for a window and the lookup raises.
(test-equal '(#t #t)
  (in-frame
   (frame-with "wmarg")
   (lambda ()
     (let* ((frame (*current-frame*))
            (left (frame-selected-window frame))
            (right (split-window-right #f left)))
       (select-window left)
       (let ((found (windmove-find-other-window 'right 1)))
         (windmove-right 1)
         (list (eq? found right)
               (eq? (selected-window) right)))))))

;;----------------------------------------------------------------------
;; Creating windows (`windmove-create-window`)
;;----------------------------------------------------------------------

(test-equal '(#t #t)
  (in-frame
   (frame-with "wmcreate")
   (lambda ()
     (parameterize ((*windmove-create-window* #t))
       (let ((before (selected-window)))
         (windmove-right)
         (list (not (eq? (selected-window) before))
               (= 2 (length (window-list)))))))))

;;----------------------------------------------------------------------
;; Directional display (`windmove-display-in-direction`)
;;----------------------------------------------------------------------

;; The override is installed by `windmove-display-right` and used by the
;; next command's `switch-to-buffer` (through
;; `switch-to-buffer-obey-display-actions`, which the override turns on).
;; The exit function removes the post-command-hook entry.
(test-equal '(#t #t #t)
  (in-frame
   (frame-with "wmdisp")
   (lambda ()
     (let* ((old (selected-window))
            (buffer (get-buffer-create "wmdisp-target"))
            (exit (windmove-display-right #f)))
       ;; `unwind-protect` is not a library binding; the exit thunk is
       ;; the cleanup, as Emacs's unwind-protect's is.
       (dynamic-wind
        (lambda () #f)
        (lambda ()
          (switch-to-buffer buffer)
          (list (= 2 (length (window-list)))
                (eq? buffer (window-buffer (selected-window)))
                (not (eq? (selected-window) old))))
        (lambda () (exit)))))))

;;----------------------------------------------------------------------
;; Deletion (`windmove-delete-in-direction`)
;;----------------------------------------------------------------------

(test-equal '(#t #t)
  (in-frame
   (frame-with "wmdelete")
   (lambda ()
     (let* ((frame (*current-frame*))
            (left (frame-selected-window frame)))
       (split-window-right #f left)
       (select-window left)
       (windmove-delete-right #f)
       (list (= 1 (length (window-list)))
             (eq? (selected-window) left))))))

;; ARG 0 deletes the selected window and selects the one in DIR.
(test-equal '(#t #t)
  (in-frame
   (frame-with "wmdelete0")
   (lambda ()
     (let* ((frame (*current-frame*))
            (left (frame-selected-window frame))
            (right (split-window-right #f left)))
       (select-window left)
       (windmove-delete-right 0)
       (list (= 1 (length (window-list)))
             (eq? (selected-window) right))))))

;;----------------------------------------------------------------------
;; Swapping states (`windmove-swap-states-in-direction`)
;;----------------------------------------------------------------------

(test-equal '(#t #t #t)
  (in-frame
   (frame-with "wmswap-a")
   (lambda ()
     (let* ((frame (*current-frame*))
            (left (frame-selected-window frame))
            (right (split-window-right #f left))
            (other (get-buffer-create "wmswap-b")))
       (set-window-buffer! right other)
       (select-window left)
       (windmove-swap-states-right)
       ;; Emacs measured: the left window's state, the `selected' slot
       ;; included, is put into the right window, so the right one ends
       ;; up selected (`window-swap-states nil w2' answers `(nil t t)').
       (list (eq? other (window-buffer left))
             (eq? (get-buffer-create "wmswap-a") (window-buffer right))
             (eq? (selected-window) right))))))

;;----------------------------------------------------------------------
;; Keybindings (`windmove-install-defaults` and the installers)
;;----------------------------------------------------------------------

(test-equal (list windmove-right windmove-left #f)
  (in-frame
   (frame-with "wmkeys")
   (lambda ()
     (windmove-default-keybindings)
     (let ((right (lookup-key windmove-mode-map (kbd "S-<right>")))
           (left (lookup-key windmove-mode-map (kbd "S-<left>"))))
       (customize-set-variable '*windmove-default-keybindings* #f)
       (list right left
             (lookup-key windmove-mode-map (kbd "S-<right>")))))))

(test-equal (list windmove-delete-right windmove-swap-states-right)
  (in-frame
   (frame-with "wmkeys2")
   (lambda ()
     (windmove-delete-default-keybindings)
     (windmove-swap-states-default-keybindings)
     (let ((del (lookup-key windmove-mode-map (kbd "C-x S-<right>")))
           (swap (lookup-key windmove-mode-map (kbd "S-s-<right>"))))
       (customize-set-variable '*windmove-delete-default-keybindings* #f)
       (customize-set-variable '*windmove-swap-states-default-keybindings* #f)
       (list del swap)))))

(test-assert (command-record-named "windmove-mode"))
(test-assert (command-record-named "windmove-left"))
(test-assert (command-record-named "windmove-display-right"))
(test-assert (command-record-named "windmove-swap-states-left"))

;;----------------------------------------------------------------------
;; The obsolete compatibility helpers still answer
;;----------------------------------------------------------------------

(test-equal '(1 . 2)
  (windmove-coord-add '(1 . 0) '(0 . 2)))

(test-equal 5 (windmove-constrain-to-range 5 1 9))
(test-equal 9 (windmove-constrain-to-range 12 1 9))
(test-equal 1 (windmove-constrain-around-range 12 1 9))

;; `windmove-reference-loc` answers a (COL . ROW) pair for a window.
(test-equal #t
  (in-frame
   (frame-with "wmref")
   (lambda ()
     (pair? (windmove-reference-loc #f (selected-window))))))

(test-end "schemacs_windmove")
