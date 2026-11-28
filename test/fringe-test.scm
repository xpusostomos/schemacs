;; Tests for `(schemacs fringe)', the port of `src/fringe.c' and
;; `lisp/fringe.el'.
;;
;; The standard bitmap data, the registry, the logical-indicator
;; mappings and the `fringe.el' styles are values, so they are asked
;; directly; every expectation was measured in Emacs 31.1 first.
;; Drawing is a Gtk backend test (`pgtk-test.scm'), because a bitmap is
;; pixels.
;;-------------------------------------------------------------
(import
 (scheme base)
 (scheme char)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs symbol-props) get put)
 (only (schemacs buffer)
       allocate-buffer current-buffer set-buffer-local-value!
       with-current-buffer)
 (only (schemacs fringe)
       *fringe-bitmaps* *fringe-faces* *max-used-fringe-bitmap*
       standard-fringe-bitmap-count
       <fringe-bitmap> fringe-bitmap? fringe-bitmap-bits
       fringe-bitmap-height fringe-bitmap-width fringe-bitmap-period
       fringe-bitmap-align fringe-bitmap-dynamic?
       lookup-fringe-bitmap get-fringe-bitmap-name get-fringe-bitmap-data
       fringe-bitmap-face
       define-fringe-bitmap destroy-fringe-bitmap set-fringe-bitmap-face
       fringe-bitmaps-at-pos
       fringe-align-center fringe-align-top fringe-align-bottom
       *fringe-indicator-alist* fringe-indicator-alist
       set!fringe-indicator-alist
       *fringe-cursor-alist* fringe-cursor-alist set!fringe-cursor-alist
       *indicate-empty-lines* indicate-empty-lines set!indicate-empty-lines
       *indicate-buffer-boundaries* indicate-buffer-boundaries
       set!indicate-buffer-boundaries
       get-logical-fringe-bitmap get-logical-cursor-bitmap
       fringe-bitmap-p fringe-styles
       set-fringe-mode-1 set-fringe-mode fringe--check-style
       fringe-mode-initialize *fringe-mode* fringe-mode-value
       set-fringe-mode-value! fringe-query-style fringe-mode
       set-fringe-style fringe-columns fringe-custom-set-bitmap
       *fringe-completing-read-function*
       set-fringe-completing-read-function!)
 (only (schemacs frame) *default-frame-alist*))

(test-begin "schemacs_editor_fringe")

;;--------------------------------------------------------------------
;; The standard registry
;;--------------------------------------------------------------------

(test-begin "schemacs_editor_fringe_registry")

(test-equal "the standard table has the C's 25 slots"
            25 standard-fringe-bitmap-count)

(test-equal "the standard symbols carry the C's indices"
  '(1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24)
  (map (lambda (s) (get s 'fringe))
       '(question-mark exclamation-mark left-arrow right-arrow up-arrow
         down-arrow left-curly-arrow right-curly-arrow large-circle
         left-triangle right-triangle top-left-angle top-right-angle
         bottom-left-angle bottom-right-angle left-bracket right-bracket
         filled-rectangle hollow-rectangle filled-square hollow-square
         vertical-bar horizontal-bar empty-line)))

(test-equal "a standard bitmap's data is the C's"
  (list 8 8 0 fringe-align-center
        #(60 62 3 39 63 62 60 62))
  (let ((fb (get-fringe-bitmap-data 8)))
    (list (fringe-bitmap-height fb) (fringe-bitmap-width fb)
          (fringe-bitmap-period fb) (fringe-bitmap-align fb)
          (fringe-bitmap-bits fb))))

(test-equal "the up arrow is top-aligned and the down arrow bottom"
  (list fringe-align-top fringe-align-bottom)
  (list (fringe-bitmap-align (get-fringe-bitmap-data 5))
        (fringe-bitmap-align (get-fringe-bitmap-data 6))))

(test-equal "the empty-line bitmap repeats every three rows"
  (list 72 8 3 fringe-align-top)
  (let ((fb (get-fringe-bitmap-data 24)))
    (list (fringe-bitmap-height fb) (fringe-bitmap-width fb)
          (fringe-bitmap-period fb) (fringe-bitmap-align fb))))

(test-equal "the name of an index is its symbol"
  'right-curly-arrow (get-fringe-bitmap-name 8))

(test-equal "the name of an unknown index is the index"
  99 (get-fringe-bitmap-name 99))

(test-equal "fringe-bitmap-p answers the index, as fringe.el does"
  (list 3 #f) (list (fringe-bitmap-p 'left-arrow)
                    (fringe-bitmap-p 'no-such-bitmap)))

(test-end "schemacs_editor_fringe_registry")

;;--------------------------------------------------------------------
;; define / destroy / face
;;--------------------------------------------------------------------

(test-begin "schemacs_editor_fringe_define")

(test-equal "a new bitmap takes the next slot and keeps its rows"
  (list 25 #t 2 8 0 fringe-align-center #(170 187))
  (let ((name 'fringe-test-user))
    (define-fringe-bitmap name (vector #xaa #xbb) 2 8 'center)
    (let ((fb (get-fringe-bitmap-data (lookup-fringe-bitmap name))))
      (list (get name 'fringe) (fringe-bitmap-dynamic? fb)
            (fringe-bitmap-height fb) (fringe-bitmap-width fb)
            (fringe-bitmap-period fb) (fringe-bitmap-align fb)
            (fringe-bitmap-bits fb)))))

(test-equal "a HEIGHT taller than BITS pads it symmetrically"
  #(0 170 187 0)
  (let ((name 'fringe-test-pad))
    (define-fringe-bitmap name (vector #xaa #xbb) 4 8 'top)
    (fringe-bitmap-bits (get-fringe-bitmap-data
                         (lookup-fringe-bitmap name)))))

(test-equal "PERIODIC makes a 255-row table with the period remembered"
  (list 255 1 #xaa)
  (let ((name 'fringe-test-periodic))
    (define-fringe-bitmap name (vector #xaa) 1 8 '(center t))
    (let ((fb (get-fringe-bitmap-data (lookup-fringe-bitmap name))))
      (list (fringe-bitmap-height fb) (fringe-bitmap-period fb)
            (vector-ref (fringe-bitmap-bits fb) 0)))))

(test-assert "a width outside 1..16 signals"
  (guard (e (else #t))
    (define-fringe-bitmap 'fringe-test-wide (vector 1) 1 17)
    #f))

(test-assert "a bad ALIGN signals"
  (guard (e (else #t))
    (define-fringe-bitmap 'fringe-test-align (vector 1) 1 8 'middle)
    #f))

(destroy-fringe-bitmap 'fringe-test-user)
(destroy-fringe-bitmap 'fringe-test-pad)
(destroy-fringe-bitmap 'fringe-test-periodic)

(test-equal "destroying a user bitmap frees its slot"
  (list #f 0 25)
  (let ((name 'fringe-test-destroy))
    (define-fringe-bitmap name (vector 1) 1 8 'center)
    (let ((slot (get name 'fringe)))
      (destroy-fringe-bitmap name)
      (list (get name 'fringe) (lookup-fringe-bitmap name)
            *max-used-fringe-bitmap*))))

(test-equal "redefining and destroying a standard bitmap restores the C data"
  '(#t #t 3)
  (let ((original (fringe-bitmap-bits (get-fringe-bitmap-data 3))))
    (define-fringe-bitmap 'left-arrow (vector #xff #xff) 2 8 'center)
    (define before (fringe-bitmap-bits (get-fringe-bitmap-data 3)))
    (destroy-fringe-bitmap 'left-arrow)
    (let ((after (fringe-bitmap-bits (get-fringe-bitmap-data 3))))
      (list (not (equal? original before)) (equal? original after)
            (lookup-fringe-bitmap 'left-arrow)))))

(test-equal "a bitmap face is stored and reset"
  (list 'bold #f)
  (begin
    (set-fringe-bitmap-face 'left-arrow 'bold)
    (let ((before (fringe-bitmap-face 3)))
      (destroy-fringe-bitmap 'left-arrow)
      (list before (fringe-bitmap-face 3)))))

(test-assert "a face for an undefined bitmap signals"
  (guard (e (else #t))
    (set-fringe-bitmap-face 'no-such-bitmap 'bold)
    #f))

(destroy-fringe-bitmap 'fringe-test-user)
(destroy-fringe-bitmap 'fringe-test-pad)
(destroy-fringe-bitmap 'fringe-test-periodic)
(destroy-fringe-bitmap 'fringe-test-wide)
(destroy-fringe-bitmap 'fringe-test-align)

(test-end "schemacs_editor_fringe_define")

;;--------------------------------------------------------------------
;; The logical indicator and cursor alists
;;--------------------------------------------------------------------

(test-begin "schemacs_editor_fringe_logical")

(test-equal "the default continuation maps left/right to the curly arrows"
  (list 7 8)
  (list (get-logical-fringe-bitmap 'continuation #f #f)
        (get-logical-fringe-bitmap 'continuation #t #f)))

(test-equal "the default truncation maps to the straight arrows"
  (list 3 4)
  (list (get-logical-fringe-bitmap 'truncation #f #f)
        (get-logical-fringe-bitmap 'truncation #t #f)))

(test-equal "a buffer-local single bitmap is used for both sides"
  (list 11 11)
  (let ((ed (allocate-buffer)))
    (set-buffer-local-value! ed 'fringe-indicator-alist
                             '((continuation . right-triangle)))
    (with-current-buffer ed
      (list (get-logical-fringe-bitmap 'continuation #f #f)
            (get-logical-fringe-bitmap 'continuation #t #f)))))

(test-equal "a four-slot list gives the partial bitmaps"
  (list 10 11 3 4)
  (let ((ed (allocate-buffer)))
    (set-buffer-local-value! ed 'fringe-indicator-alist
                             '((continuation left-arrow right-arrow
                                             left-triangle right-triangle)))
    (with-current-buffer ed
      (list (get-logical-fringe-bitmap 'continuation #f #t)
            (get-logical-fringe-bitmap 'continuation #t #t)
            (get-logical-fringe-bitmap 'continuation #f #f)
            (get-logical-fringe-bitmap 'continuation #t #f)))))

(test-equal "t falls through to the default alist"
  (list 7 8 7 8)
  (let ((ed (allocate-buffer)))
    (set-buffer-local-value! ed 'fringe-indicator-alist
                             '((continuation t t t t)))
    (with-current-buffer ed
      (list (get-logical-fringe-bitmap 'continuation #f #t)
            (get-logical-fringe-bitmap 'continuation #t #t)
            (get-logical-fringe-bitmap 'continuation #f #f)
            (get-logical-fringe-bitmap 'continuation #t #f)))))

(test-equal "a nil local entry means no bitmap"
  (list 0 0)
  (let ((ed (allocate-buffer)))
    (set-buffer-local-value! ed 'fringe-indicator-alist
                             '((continuation)))
    (with-current-buffer ed
      (list (get-logical-fringe-bitmap 'continuation #f #f)
            (get-logical-fringe-bitmap 'continuation #t #f)))))

(test-equal "the default cursor alist is the C's"
  (list 18 19 22 23 21)
  (list (get-logical-cursor-bitmap 'box)
        (get-logical-cursor-bitmap 'hollow)
        (get-logical-cursor-bitmap 'bar)
        (get-logical-cursor-bitmap 'hbar)
        (get-logical-cursor-bitmap 'hollow-small)))

(test-equal "a nil local cursor entry means no bitmap"
  0
  (let ((ed (allocate-buffer)))
    (set-buffer-local-value! ed 'fringe-cursor-alist '((box)))
    (with-current-buffer ed (get-logical-cursor-bitmap 'box))))

(test-end "schemacs_editor_fringe_logical")

;;--------------------------------------------------------------------
;; The buffer-local options
;;--------------------------------------------------------------------

(test-begin "schemacs_editor_fringe_locals")

(test-equal "indicate-empty-lines is buffer-local with a global default"
  (list #t #f #f)
  (let ((ed (allocate-buffer)))
    (with-current-buffer ed (set!indicate-empty-lines #t))
    (list (with-current-buffer ed (indicate-empty-lines))
          (*indicate-empty-lines*)
          (with-current-buffer (allocate-buffer) (indicate-empty-lines)))))

(test-equal "indicate-buffer-boundaries is buffer-local"
  (list 'left #f)
  (let ((ed (allocate-buffer)))
    (with-current-buffer ed (set!indicate-buffer-boundaries 'left))
    (list (with-current-buffer ed (indicate-buffer-boundaries))
          (*indicate-buffer-boundaries*))))

(test-end "schemacs_editor_fringe_locals")

;;--------------------------------------------------------------------
;; fringe.el: styles, commands and the small helpers
;;--------------------------------------------------------------------

(test-begin "schemacs_editor_fringe_styles")

(test-equal "the styles are fringe.el's alist"
  '(("default" . #f) ("no-fringes" . 0) ("right-only" . (0 . #f))
    ("left-only" . (#f . 0)) ("half-width" . (4 . 4))
    ("minimal" . (1 . 1)))
  fringe-styles)

(test-assert "a style of the wrong shape signals"
  (guard (e (else #t))
    (fringe--check-style "wide")
    #f))

(test-equal "fringe-mode updates default-frame-alist"
  (list 0 0)
  (let ((saved (*default-frame-alist*)))
    (dynamic-wind
      (lambda () #t)
      (lambda ()
        (fringe-mode 0)
        (list (cdr (assq 'left-fringe (*default-frame-alist*)))
              (cdr (assq 'right-fringe (*default-frame-alist*)))))
      (lambda () (*default-frame-alist* saved)))))

(test-equal "fringe-mode accepts a left/right pair"
  (list 4 2)
  (let ((saved (*default-frame-alist*)))
    (dynamic-wind
      (lambda () #t)
      (lambda ()
        (fringe-mode '(4 . 2))
        (list (cdr (assq 'left-fringe (*default-frame-alist*)))
              (cdr (assq 'right-fringe (*default-frame-alist*)))))
      (lambda () (*default-frame-alist* saved)))))

(test-equal "fringe-query-style maps a name to its width"
  '(1 . 1)
  (let ((old (*fringe-completing-read-function*)))
    (dynamic-wind
      (lambda () #t)
      (lambda ()
        (set-fringe-completing-read-function!
         (lambda (prompt collection require-match) "minimal"))
        (fringe-query-style))
      (lambda () (*fringe-completing-read-function* old)))))

(test-equal "the option accessor is the variable Emacs calls fringe-mode"
  '(4 0)
  (let ((old (fringe-mode-value)))
    (dynamic-wind
      (lambda () #t)
      (lambda ()
        (set-fringe-mode-value! 4)
        (let ((a (fringe-mode-value)))
          (set-fringe-mode-value! 0)
          (list a (fringe-mode-value))))
      (lambda () (set-fringe-mode-value! old)))))

(test-end "schemacs_editor_fringe_styles")

(test-end "schemacs_editor_fringe")
