(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (guile) setvbuf)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display)
 (only (schemacs frame) *current-frame* new-frame *pre-command-hook*)
 (only (schemacs buffer)
       allocate-buffer with-current-buffer
       make-overlay overlay-put overlay-get overlay-start overlay-end
       overlay-buffer)
 (only (schemacs editfns) insert goto-char)
 (only (schemacs timefns) time-add)
 (only (schemacs faces)
       defface face-attribute face-background face-extend-p facep
       set-face-attribute *frame-background-mode-function*
       *frame-background-mode*)
 (only (schemacs face-remap) face-remapping-alist)
 (only (schemacs core timer)
       timerp timer-function cancel-timer *timer-list*)
 (only (schemacs symbol-props) get)
 (prefix (schemacs pulse) p:))

;; Unbuffered output, so a run that hangs shows where it got to.
(setvbuf (current-output-port) 'none)

;; Tests for `(schemacs pulse)', which mirrors GNU Emacs's `lisp/pulse.el'.
;; Every expectation was measured on Emacs 31.1 first in batch (where
;; the default face has no background and `pulse-flag' is nil), with the
;; same face attributes set by hand for the cases that need colour.
;;
;; A display and frame are made because `pulse-momentary-highlight-one-line'
;; calls `vertical-motion', which needs a selected window.
(current-display (make <test-display>))
(*current-frame* (new-frame (allocate-buffer) 24 80))

;; The default face gets a colour so `pulse-available-p' answers true,
;; exactly as it does on a windowed frame with a background.  The
;; background-mode hook is off here: setting the default background with
;; no background mode recorded yet would recalculate the faces from
;; `defface' specs and reset it within this headless setup.
(parameterize ((*frame-background-mode-function* #f)
               (*frame-background-mode* 'light))
  (set-face-attribute 'default #f ':background "white"))

(test-begin "schemacs_editor_pulse")

;;----------------------------------------------------------------
;; Availability, faces and options
;;----------------------------------------------------------------

(test-equal "pulse-available-p and pulse-flag defaults"
  '(#t #f #t #t)
  (list (p:pulse-available-p)
        ;; the standard was evaluated when pulse loaded, before the face
        ;; had a colour
        (p:*pulse-flag*)
        (facep 'pulse-highlight-face)
        (facep 'pulse-highlight-start-face)))

(test-equal "the numeric options and face duration"
  '(10 0.03 0.03)
  (list (p:*pulse-iterations*) (p:*pulse-delay*) (p:*pulse-face-duration*)))

;;----------------------------------------------------------------
;; pulse-reset-face
;;----------------------------------------------------------------

(set-face-attribute 'pulse-highlight-start-face #f
                    ':background "#112233" ':extend #t)
(defface 'my-pulse-face '((#t :background "#445566" :extend #f)) "A test face.")

(test-equal "pulse-reset-face copies the start face and records :startface"
  '("#112233" #t pulse-highlight-start-face 0)
  (begin
    (set! p:pulse-momentary-iteration 5)
    (p:pulse-reset-face)
    (list (face-background 'pulse-highlight-face #f #t)
          (face-extend-p 'pulse-highlight-face #f #t)
          (get 'pulse-highlight-face ':startface)
          p:pulse-momentary-iteration)))

(test-equal "pulse-reset-face copies an explicit face"
  '("#445566" #f my-pulse-face)
  (begin
    (set-face-attribute 'my-pulse-face #f
                        ':background "#445566" ':extend #f)
    (p:pulse-reset-face 'my-pulse-face)
    (list (face-background 'pulse-highlight-face #f #t)
          (face-extend-p 'pulse-highlight-face #f #t)
          (get 'pulse-highlight-face ':startface))))

;;----------------------------------------------------------------
;; The fallback: unchanging highlight until the next command
;;----------------------------------------------------------------

(test-equal "pulse-momentary-highlight-overlay with pulse-flag nil"
  '(italic bold 1 7 1 #t bold 7 0 #f)
  (with-current-buffer (allocate-buffer)
    (insert "abcdef")
    (parameterize ((p:*pulse-flag* #f)
                   (*pre-command-hook* '()))
      (set! p:pulse-momentary-overlay #f)
      (set! p:pulse-momentary-timer #f)
      (let ((o (make-overlay 2 5)))
        (overlay-put o 'face 'bold)
        (overlay-put o 'priority 7)
        (p:pulse-momentary-highlight-overlay o 'italic)
        (let ((during
               (list (overlay-get o 'face)
                     (overlay-get o 'original-face)
                     (overlay-get o 'priority)
                     (overlay-get o 'original-priority)
                     (length (*pre-command-hook*))
                     (eq? p:pulse-momentary-overlay o))))
          (p:pulse-momentary-unhighlight)
          (append during
                  (list (overlay-get o 'face)
                        (overlay-get o 'priority)
                        (length (*pre-command-hook*))
                        p:pulse-momentary-overlay)))))))

(test-equal "with no face argument the start face is used"
  'pulse-highlight-start-face
  (with-current-buffer (allocate-buffer)
    (insert "abcdef")
    (parameterize ((p:*pulse-flag* #f)
                   (*pre-command-hook* '()))
      (set! p:pulse-momentary-overlay #f)
      (set! p:pulse-momentary-timer #f)
      (let ((o (make-overlay 2 5)))
        (overlay-put o 'face 'bold)
        (overlay-put o 'priority 7)
        (p:pulse-momentary-highlight-overlay o)
        (let ((face (overlay-get o 'face)))
          (p:pulse-momentary-unhighlight)
          face)))))

(test-equal "pulse-flag never leaves the overlay's face and hooks alone"
  '(bold bold 1 0 bold 7)
  (with-current-buffer (allocate-buffer)
    (insert "abcdef")
    (parameterize ((p:*pulse-flag* 'never)
                   (*pre-command-hook* '()))
      (set! p:pulse-momentary-overlay #f)
      (set! p:pulse-momentary-timer #f)
      (let ((o (make-overlay 2 5)))
        (overlay-put o 'face 'bold)
        (overlay-put o 'priority 7)
        (p:pulse-momentary-highlight-overlay o 'italic)
        (let ((during (list (overlay-get o 'face)
                            (overlay-get o 'original-face)
                            (overlay-get o 'priority)
                            (length (*pre-command-hook*)))))
          (p:pulse-momentary-unhighlight)
          (append during
                  (list (overlay-get o 'face)
                        (overlay-get o 'priority))))))))

;;----------------------------------------------------------------
;; The pulsing path
;;----------------------------------------------------------------

(test-equal "pulse-momentary-highlight-region pulsing and pulse-tick"
  '(pulse-highlight-face #t "#112233" 0
    1 "#111111" 2 "#222222" #f 0 0 #f)
  (with-current-buffer (allocate-buffer)
    (insert "abcdef")
    (parameterize ((p:*pulse-flag* #t)
                   (p:*pulse-iterations* 3)
                   (p:*pulse-delay* 0.03)
                   (*pre-command-hook* '()))
      (set! p:pulse-momentary-overlay #f)
      (set! p:pulse-momentary-timer #f)
      (set! p:pulse-momentary-iteration 0)
      (p:pulse-momentary-highlight-region 2 5)
      (let* ((overlay p:pulse-momentary-overlay)
             (during (list (overlay-get overlay 'face)
                           (timerp p:pulse-momentary-timer)
                           (face-background 'pulse-highlight-face #f #t)
                           (length (*pre-command-hook*))))
             (colors (list "#111111" "#222222")))
        (p:pulse-tick colors (time-add #f 100))
        (let ((tick1 (list p:pulse-momentary-iteration
                           (face-background 'pulse-highlight-face #f #t))))
          (p:pulse-tick colors (time-add #f 100))
          (let ((tick2 (list p:pulse-momentary-iteration
                             (face-background 'pulse-highlight-face #f #t))))
            (p:pulse-tick colors (time-add #f -1))
            (append during tick1 tick2
                    (list p:pulse-momentary-overlay
                          p:pulse-momentary-iteration
                          (length (*pre-command-hook*))
                          (overlay-buffer overlay)))))))))

;;----------------------------------------------------------------
;; One line, the hook function and pulse-faces
;;----------------------------------------------------------------

(test-equal "pulse-momentary-highlight-one-line covers the line at point"
  '(7 13 pulse-highlight-start-face)
  (with-current-buffer (allocate-buffer)
    (insert "line1\nline2\nline3\n")
    (goto-char 8)
    (parameterize ((p:*pulse-flag* #f)
                   (*pre-command-hook* '()))
      (p:pulse-momentary-highlight-one-line)
      (let ((o p:pulse-momentary-overlay))
        (let ((answer (list (overlay-start o)
                            (overlay-end o)
                            (overlay-get o 'face))))
          (p:pulse-momentary-unhighlight)
          answer)))))

(test-equal "pulse-line-hook-function follows pulse-command-advice-flag"
  '(#t #t)
  (with-current-buffer (allocate-buffer)
    (insert "line1\nline2\n")
    (goto-char 1)
    (parameterize ((p:*pulse-flag* #f)
                   (*pre-command-hook* '()))
      (set! p:pulse-command-advice-flag #f)
      (p:pulse-line-hook-function)
      (let ((off (not (and p:pulse-momentary-overlay #t))))
        (set! p:pulse-command-advice-flag #t)
        (p:pulse-line-hook-function)
        (let ((on (and p:pulse-momentary-overlay #t)))
          (p:pulse-momentary-unhighlight)
          (set! p:pulse-command-advice-flag #f)
          (list off on))))))

(test-equal "pulse-faces remaps and restores when the duration is zero"
  '(() ())
  (with-current-buffer (allocate-buffer)
    (insert "abcdef")
    (parameterize ((p:*pulse-face-duration* 0))
      (list (begin (p:pulse-faces '(bold) '(:background "red"))
                   (face-remapping-alist))
            (face-remapping-alist)))))

(test-equal "pulse-faces schedules its removal for a long duration"
  '(1 #t ())
  (with-current-buffer (allocate-buffer)
    (insert "abcdef")
    (parameterize ((p:*pulse-face-duration* 100))
      (let ((before (length (*timer-list*))))
        (p:pulse-faces '(bold) '(:background "red"))
        (let* ((timers (*timer-list*))
               (timer (list-ref timers (- (length timers) 1)))
               (during (equal? (face-remapping-alist)
                               '((bold (:background "red") bold))))
               (count (- (length timers) before)))
          (cancel-timer timer)
          ((timer-function timer))
          (list count during (face-remapping-alist)))))))

(test-end "schemacs_editor_pulse")
