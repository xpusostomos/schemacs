;; Tests for `(schemacs vc ediff-wind)': the control-frame parameters,
;; the control-buffer identifiers, the window queries and the
;; lowest-window selection.
;;
;; Every expectation was measured on Emacs 31.1 with `(require 'ediff)'
;; in `emacs -Q --batch' first (the two-buffer setups below run on the
;; batch frame, which is a terminal frame like this tree's plain one).
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs vc ediff-wind)
       ediff-control-frame-parameters ediff-window-alist
       ediff-make-narrow-control-buffer-id ediff-make-base-title
       ediff-make-wide-control-buffer-id ediff-frame-has-dedicated-windows
       ediff-window-ok-for-display ediff-select-lowest-window
       ediff-get-visible-buffer-window ediff-setup-windows-plain
       ediff-setup-windows-default ediff-window-setup-function
       ediff-get-window-by-clicking)
 (only (schemacs vc ediff-init)
       ediff-control-buffer-suffix set!ediff-control-buffer-suffix
       ediff-current-difference set!ediff-current-difference
       ediff-number-of-differences set!ediff-number-of-differences)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       with-current-buffer current-buffer get-buffer-create buffer-name)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* frame-selected-window set-window-buffer!
       window-dedicated-p set-window-dedicated-p selected-window
       window-top window-live-p select-window window-list)
 (only (schemacs window) split-window-below)
 (only (schemacs fns) string-search)
 (only (schemacs faces) *window-system*)
 (only (schemacs editfns) insert)
 (only (schemacs textprop) get-text-property)
 (only (schemacs dispnew) current-display)
 (only (schemacs test-display) <test-display> test-display-script
       set!test-display-script)
 (only (oop goops) make))

(define %buffer (allocate-buffer))
(define %frame (new-frame %buffer 24 80))

(test-begin "schemacs_vc_ediff_wind")

;;----------------------------------------------------------------
;; The control-frame parameter alist
;;----------------------------------------------------------------
(test-equal "the control frame's parameters are Emacs's"
  '(16 "Ediff")
  (list (length ediff-control-frame-parameters)
        (cdr (assq 'name ediff-control-frame-parameters))))

(test-equal "the window-type alist maps both the symbol and the character"
  'ediff-window-A
  (cdr (assq 'A ediff-window-alist)))

;;----------------------------------------------------------------
;; The control buffer's identifiers
;;----------------------------------------------------------------
(test-equal "the narrow id is the base title and the difference number"
  '("Ediff<1> 1/3" "Ediff<1>" "Ediff<1> _/3")
  (parameterize ((*current-buffer* %buffer)
                 (*current-frame* %frame) (*frame-list* (list %frame))
                 (*echo-area-buffer* #f))
    (set!ediff-control-buffer-suffix "<1>")
    (set!ediff-number-of-differences 3)
    (set!ediff-current-difference 0)
    (let ((one (list (ediff-make-narrow-control-buffer-id)
                     (ediff-make-base-title))))
      (set!ediff-current-difference -1)
      (append one (list (ediff-make-narrow-control-buffer-id))))))

(test-assert "the wide id names the current difference"
  (parameterize ((*current-buffer* %buffer))
    (set!ediff-current-difference 1)
    (set!ediff-number-of-differences 4)
    (let ((id (ediff-make-wide-control-buffer-id)))
      (and (string? (car id))
           (string-search "diff 2 of 4" (car id))
           (eq? (get-text-property 5 'face (car id)) 'mode-line-buffer-id)
           #t))))

;;----------------------------------------------------------------
;; The frame/window queries
;;----------------------------------------------------------------
(parameterize ((*current-buffer* %buffer)
               (*current-frame* %frame) (*frame-list* (list %frame))
               (*echo-area-buffer* #f))
  (set-window-buffer! (frame-selected-window %frame) %buffer)
  (test-equal "a lone window on a frame is ok for display"
    '(#t #f #t)
    (list (ediff-window-ok-for-display (selected-window))
          (ediff-frame-has-dedicated-windows %frame)
          #t))
  (set-window-dedicated-p (selected-window) #t)
  (test-equal "a dedicated window makes its frame unsuitable"
    #t
    (ediff-frame-has-dedicated-windows %frame))
  (set-window-dedicated-p (selected-window) #f))

;;----------------------------------------------------------------
;; The lowest window
;;----------------------------------------------------------------
(test-equal "the lowest window is the bottom one"
  #t
  (parameterize ((*current-buffer* %buffer)
                 (*current-frame* %frame) (*frame-list* (list %frame))
                 (*echo-area-buffer* #f))
    (let ((frame %frame))
      (set-window-buffer! (frame-selected-window frame) %buffer)
      (let ((top (selected-window)))
        (split-window-below)
        (let ((bottom (cadr (window-list))))
          (select-window top)
          (ediff-select-lowest-window)
          (and (eq? (selected-window) bottom)
               (> (window-top bottom) (window-top top))
               #t))))))

(test-equal "an unshown buffer has no visible window"
  #f
  (ediff-get-visible-buffer-window (get-buffer-create "never-shown-buffer")))

;;----------------------------------------------------------------
;; The setup dispatch on a terminal falls back to the plain setup
;;----------------------------------------------------------------
(test-equal "the setup option's standard is the default dispatcher"
  #t
  (eq? (ediff-window-setup-function) ediff-setup-windows-default))

;; `ediff-get-window-by-clicking` (`ediff-wind.el:267'): ignores a
;; non-mouse event, takes the click's window, and discards the release.
(define %click-display (make <test-display>))
(current-display %click-display)
(define %click-frame
  (new-frame (get-buffer-create "*ediff-click*") 24 80))
(parameterize ((*current-frame* %click-frame)
               (*frame-list* (list %click-frame))
               (*echo-area-buffer* #f))
  (let* ((w (selected-window))
         (click (list 'down-mouse-1 (list w 1 (cons 1 1) 0)))
         (release (list 'mouse-1 (list w 1 (cons 1 1) 0))))
    (set!test-display-script
     %click-display (list 'a click release))
    (test-assert "ediff-get-window-by-clicking returns the clicked window"
      (eq? (ediff-get-window-by-clicking #f #f 1) w))))

(test-end "schemacs_vc_ediff_wind")
