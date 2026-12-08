;; Tests for `(schemacs core cursor-sensor)' - the `cursor-intangible'
;; and `cursor-sensor-functions' machinery `magit-section.el' drives.
;; Every expectation is Emacs 31.1's own answer, measured with
;; `emacs -Q --batch' on the same buffer and window (see DEPARTURES.md's
;; 2026-12-04 section).
;;
;; The fixture is a frame on a six-character buffer, "abcdef", with the
;; property on [2, 5) - so point 3 is inside it and point 1 and 6 are
;; outside. The window is the frame's selected window.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display)
 (only (schemacs buffer) allocate-buffer *current-buffer* buffer-local-value
       current-buffer local-variable-p)
 (only (schemacs frame) *current-frame* *echo-area-buffer* *frame-list*
       *post-command-hook* new-frame selected-window set-window-point
       window-point window-parameter set-window-parameter)
 (only (schemacs simple) *pre-redisplay-functions*)
 (only (schemacs editfns) insert point-min point-max)
 (only (schemacs textprop) get-char-property put-text-property)
 (only (schemacs core cursor-sensor) cursor-sensor--intangible-p
       cursor-sensor-tangible-pos cursor-sensor-move-to-tangible
       cursor-sensor--detect cursor-sensor-mode cursor-intangible-mode
       cursor-sensor--move-to-tangible))

(define *display* (make <test-display>))
(current-display *display*)

(define (with-cs-buffer thunk)
  (let ((ed (allocate-buffer)))
    (parameterize ((*current-buffer* ed))
      (insert "abcdef"))
    (let ((f (new-frame ed 24 80)))
      (parameterize ((*current-frame* f)
                     (*frame-list* (list f))
                     (*echo-area-buffer* #f))
        (thunk f ed)))))

(test-begin "schemacs_core_cursor_sensor")

;;----------------------------------------------------------------------
;; `cursor-sensor--intangible-p' and `cursor-sensor-move-to-tangible'
;;----------------------------------------------------------------------
(with-cs-buffer
 (lambda (f ed)
   (put-text-property 2 5 'cursor-intangible #t)
   (let ((w (selected-window)))
     (test-equal "the property makes a position intangible"
       '(#t #f #f)
       (list (if (cursor-sensor--intangible-p 3 w) #t #f)
             (if (cursor-sensor--intangible-p 1 w) #t #f)
             (if (cursor-sensor--intangible-p 6 w) #t #f)))
     ;; The six rows Emacs answers for "abcdef" with [2,5) intangible:
     ;; (LAST-POINT POINT) -> the point the move answers. (Get-pos-property
     ;; makes 5 itself intangible - the property is rear-sticky - so a
     ;; point there is inside the run.)
     (define (move last point)
       (set-window-parameter w 'cursor-intangible--last-point last)
       (set-window-point w point)
       (cursor-sensor-move-to-tangible w)
       (window-point w))
     (test-equal "moving forward into the invisible text stops before it"
       2 (move 1 3))
     (test-equal "moving backward into it stops before it"
       2 (move 5 3))
     (test-equal "a forward move from the boundary crosses to the other side"
       6 (move 2 3))
     (test-equal "a backward move from the end boundary stops before"
       2 (move 4 3))
     (test-equal "a point at the property's end moves to the other side"
       6 (move 7 5))
     (test-equal "point on the property's start stays there"
       2 (move 1 2))
     (test-equal "the window's last-point parameter is recorded"
       2 (window-parameter w 'cursor-intangible--last-point)))))

;;----------------------------------------------------------------------
;; `cursor-sensor--detect' - entered, moved and left
;;----------------------------------------------------------------------
(with-cs-buffer
 (lambda (f ed)
   (let ((w (selected-window))
         (log '()))
     (put-text-property 2 5 'cursor-sensor-functions
                        (list (lambda (window pos dir)
                                (set! log (cons (list pos dir) log)))))
     (define (detect-at point)
       (set! log '())
       (set-window-point w point)
       (cursor-sensor--detect w)
       (reverse log))
     ;; The four rows Emacs logs for points 1, 3, 4 and 6.
     (test-equal "outside the property nothing is called"
       '() (detect-at 1))
     (test-equal "entering the property calls with 'entered and the old position"
       '((1 entered)) (detect-at 3))
     (test-equal "moving inside it calls with 'moved"
       '((3 moved)) (detect-at 4))
     (test-equal "leaving it calls with 'left"
       '((4 left)) (detect-at 6)))))

;;----------------------------------------------------------------------
;; The two minor modes install and remove their hooks buffer-locally
;;----------------------------------------------------------------------
(with-cs-buffer
 (lambda (f ed)
   (let ((buffer (current-buffer)))
     (cursor-sensor-mode 1)
     (test-assert "cursor-sensor-mode makes its hooks buffer-local"
       (and (local-variable-p *post-command-hook* buffer)
            (local-variable-p *pre-redisplay-functions* buffer)))
     (cursor-sensor-mode -1)
     (test-equal "turning it off removes them again"
       '(#f #f)
       (list (let ((local (and (local-variable-p *post-command-hook* buffer)
                               (buffer-local-value buffer
                                                   *post-command-hook*))))
               (if (and (pair? local) (memq cursor-sensor--detect local)) #t #f))
             (let ((local (and (local-variable-p *pre-redisplay-functions* buffer)
                               (buffer-local-value buffer
                                                   *pre-redisplay-functions*))))
               (if (and (pair? local) (memq cursor-sensor--detect local)) #t #f))))
     (cursor-intangible-mode 1)
     (test-assert "cursor-intangible-mode installs its pre-redisplay hook"
       (let ((local (and (local-variable-p *pre-redisplay-functions* buffer)
                         (buffer-local-value buffer
                                             *pre-redisplay-functions*))))
         (if (and (pair? local) (memq cursor-sensor--move-to-tangible local))
             #t #f)))
     (cursor-intangible-mode -1))))

(test-end "schemacs_core_cursor_sensor")
