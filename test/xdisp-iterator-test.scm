(import (scheme base)
        (only (srfi 64) test-begin test-end test-equal test-assert)
        (only (oop goops) make define-class define-method)
        (only (schemacs dispnew) current-display lookup-face realized-face-attributes
              window-system-display? face-metrics)
        (only (schemacs test-display) <test-display>)
        (only (schemacs frame)
              *current-frame* *current-buffer* *echo-area-buffer*
              *default-frame-alist* *frame-list* new-frame frame-selected-window
              set!%window-hscroll window-box-width frame-char-width
              set-window-start set!%window-min-hscroll
              set!%window-suspend-auto-hscroll?)
        (only (schemacs buffer) allocate-buffer with-current-buffer buffer-beg
              buffer-z set-buffer-local-value! make-overlay overlay-put
              set!buffer-auto-hscroll-mode)
        (only (schemacs editfns) insert propertize)
        (only (schemacs fns) concat)
        (only (schemacs xfaces) merge-face-ref face-attributes-empty attribute-value)
        (only (schemacs textprop) put-text-property)
        (only (schemacs glyph) make-glyph-row glyph-row-used glyph-row-glyphs
              glyph-row-start glyph-row-end glyph-row-minpos glyph-row-maxpos
              set-glyph-row-start!
              glyph-row-continued? glyph-row-truncated-on-right?
              glyph-row-continuation-lines-width glyph-row-pixel-width
              glyph-row-displays-text? glyph-row-ends-at-zv?
              glyph-row-indicate-empty-line?
              glyph-row-left-user-fringe-bitmap
              glyph-row-truncated-on-left? glyph-row-truncated-on-right?
              glyph-face-id
              make-display-pos display-pos-pos
              %glyph-char glyph-pixel-width glyph-padding? glyph-voffset)
        (only (schemacs xdisp)
              make-it init-iterator get-next-display-element
              set-iterator-to-next reseat reseat-1 it-push! it-pop!
              it-charpos set-it-charpos! it-what it-c it-len it-char-to-display
              it-face-id it-method it-sp it-position it-string
              it-stop-charpos it-line-wrap it-first-visible-x
              it-last-visible-x it-at-end? it-at-end-of-line? it-nglyphs
              it-current-x it-pixel-width it-ascent it-descent
              produce-glyphs append-glyph display-line
              it-character it-eob window-wrap word-wrap truncate get-from-buffer
              set-it-glyph-row! display-string reseat-to-string
              insert-left-trunc-glyphs pad-mode-line
              it-hpos set-it-first-visible-x! set-it-last-visible-x!
              move-it-in-display-line-to move-it-in-display-line
              move-it-past-eol move-it-to
              move-it-by-lines move-it-vertically move-it-vertically-backward
              line-bottom-y default-line-pixel-height
              start-display partial-line-height fast-move-it-horizontally
              in-display-vector-p string-from-display-spec
              window-hscroll-limited init-from-display-pos
              init-to-row-start init-to-row-end pos-visible-p
              hscrolling-current-line?
              it-start it-continuation-lines-width
              back-to-previous-line-start
              back-to-previous-visible-line-start
              reseat-at-previous-visible-line-start
              it-vpos it-current-y
              move-pos-match-or-zv move-x-reached move-line-continued
              move-line-truncated move-newline-or-cr
              move-to-x move-to-y move-to-vpos move-to-pos))

;; A headless display and frame; the iterator only needs the window's
;; geometry and the buffer's text.
(define *test-display* (make <test-display>))
(current-display *test-display*)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))

(define (with-test-buffer text thunk)
  (let* ((ed (allocate-buffer))
        (frame (new-frame ed 24 80)))
    (with-current-buffer ed (insert text))
    (parameterize ((*current-frame* frame) (*current-buffer* ed)
                   (*echo-area-buffer* #f) (*frame-list* (list frame)))
      (let ((it (make-it)))
        (init-iterator it (frame-selected-window frame)
                       (buffer-beg ed) #f 'default)
        (thunk ed it frame)))))

(define-class <gui-test-display> (<test-display>))
(define-method (window-system-display? (d <gui-test-display>)) #t)
(define-method (face-metrics (d <gui-test-display>) face-attrs)
  ;; A height-scaled font: :height N gives an ascent of N pixels, so the
  ;; display's face-height comparisons (`smaller-scroll` etc.) can see a
  ;; change. A face with no :height is the default, one pixel tall.
  (let ((h (and face-attrs (attribute-value face-attrs ':height))))
    (let ((n (if (and (number? h) (> h 0))
                 (inexact->exact (floor h))
                 1)))
      (cons n 0))))

(define (with-gui-test-buffer text thunk)
  (let* ((display (make <gui-test-display>))
         (ed (allocate-buffer)))
    (parameterize ((current-display display))
      (let* ((frame (new-frame ed 24 80)))
        (with-current-buffer ed (insert text))
        (parameterize ((*current-frame* frame) (*current-buffer* ed)
                       (*echo-area-buffer* #f) (*frame-list* (list frame)))
          (let ((it (make-it)))
            (init-iterator it (frame-selected-window frame)
                           (buffer-beg ed) #f 'default)
            (thunk ed it frame display)))))))

(define (collect it)
  ;; The iterator's elements in order: (charpos what c char-to-display
  ;; len method).
  (let loop ((out '()))
    (if (or (it-at-end? it) (not (get-next-display-element it)))
        (reverse out)
        (let ((rec (list (it-charpos it) (it-what it) (it-c it)
                         (it-char-to-display it) (it-len it)
                         (it-method it))))
          (set-iterator-to-next it #t)
          (loop (cons rec out))))))

(test-begin "schemacs_editor_display_iterator")
(define (row-char-list row)
  (let ((v (glyph-row-glyphs row))
        (n (glyph-row-used row)))
    (let loop ((i 0) (acc '()))
      (if (>= i n) (reverse acc)
          (loop (+ i 1) (cons (%glyph-char (vector-ref v i)) acc))))))

(define (row-char-list-area row area)
  (let ((v (glyph-row-glyphs row area))
        (n (glyph-row-used row area)))
    (let loop ((i 0) (acc '()))
      (if (>= i n) (reverse acc)
          (loop (+ i 1) (cons (%glyph-char (vector-ref v i)) acc))))))


(with-test-buffer "ab\tcd\nxy"
  (lambda (ed it frame)
    (test-equal "buffer text, tab and newline become display elements"
      '((1 0 97 97 1 0) (2 0 98 98 1 0) (3 0 9 9 1 0)
        (4 0 99 99 1 0) (5 0 100 100 1 0) (6 0 10 10 1 0)
        (7 0 120 120 1 0) (8 0 121 121 1 0))
      (collect it))
    (test-assert "the iterator reaches IT_EOB at ZV"
      (and (it-at-end? it) (= (buffer-z ed) (it-charpos it))))))

(with-test-buffer "\x01A"
  (lambda (ed it frame)
    (test-equal "a control character is displayed through a display vector"
      '((1 0 94 94 1 1) (1 0 65 65 1 1) (2 0 65 65 1 0))
      (collect it))))

(with-test-buffer "abcdef"
  (lambda (ed it frame)
    (put-text-property 3 5 'face 'bold)
    ;; Reseat so the face property is seen from the start.
    (reseat it (buffer-beg ed) #t)
    (let ((out (collect it)))
      (test-equal "face changes stop the iterator at the property edge"
        3 (it-stop-charpos (let ((it2 (make-it)))
                             (init-iterator it2 (frame-selected-window frame)
                                            1 #f 'default)
                             it2)))
      (test-equal "each glyph carries its position's face"
        '(0 0 1 1 0 0)
        (let ((it2 (make-it)))
          (init-iterator it2 (frame-selected-window frame) 1 #f 'default)
          (let loop ((vals '()))
            (if (or (it-at-end? it2) (not (get-next-display-element it2)))
                (reverse vals)
                (let ((fid (it-face-id it2)))
                  (set-iterator-to-next it2 #t)
                  (loop (cons fid vals)))))))
      (test-equal "collect returns the six characters"
        6 (length out)))))

(with-test-buffer "abcde"
  (lambda (ed it frame)
    (test-equal "default line wrapping uses WINDOW_WRAP"
      window-wrap (it-line-wrap it))
    (test-equal "the first visible x starts at zero without hscroll"
      0 (it-first-visible-x it))
    (test-assert "the last visible x is the text box width"
      (> (it-last-visible-x it) (it-first-visible-x it)))
    ;; Push the iterator state, move it, and restore it.
    (get-next-display-element it)
    (set-iterator-to-next it #t)
    (it-push! it)
    (set-it-charpos! it 5)
    (test-equal "moving after push leaves the stack alone" 5 (it-charpos it))
    (it-pop! it)
    (test-equal "pop_it restores the saved position and method"
      (list 2 0 0)
      (list (it-charpos it) (it-method it) (it-sp it)))))

(with-test-buffer "ab\tc\n"
  (lambda (ed it frame)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (let loop ((xs '()) (ng '()))
        (cond
         ((or (it-at-end? it) (not (get-next-display-element it)))
          (test-equal "produce_glyphs advances x by the tab's expanded width"
            '(1 2 8 9 9)
            (reverse xs))
          (test-equal "the tab becomes six spaces on a one-column display"
            '(1 1 6 1 0)
            (reverse ng))
          (test-equal "the row holds the characters and the expanded tab"
            '(97 98 32 32 32 32 32 32 99)
            (let ((v (glyph-row-glyphs row))
                  (n (glyph-row-used row)))
              (let l ((i 0) (a '()))
                (if (>= i n)
                    (reverse a)
                    (l (+ i 1) (cons (%glyph-char (vector-ref v i)) a))))))
          (test-equal "the newline consumes no glyph and adds no width"
            '(0 0) ; current_x unchanged at 9, nglyphs 0
            (list (- (it-current-x it) 9) (it-nglyphs it))))
         (else
          (produce-glyphs it)
          (set-iterator-to-next it #t)
          (loop (cons (it-current-x it) xs)
                (cons (it-nglyphs it) ng))))))))

(define (with-test-buffer-size text cols thunk)
  (let* ((ed (allocate-buffer))
         (frame (new-frame ed 24 cols)))
    (with-current-buffer ed (insert text))
    (parameterize ((*current-frame* frame) (*current-buffer* ed)
                   (*echo-area-buffer* #f) (*frame-list* (list frame)))
      (let ((it (make-it)))
        (init-iterator it (frame-selected-window frame)
                       (buffer-beg ed) #f 'default)
        (thunk ed it frame)))))

(with-test-buffer "abc\nxy"
  (lambda (ed it frame)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (test-assert "display_line returns whether the row displays text"
        (display-line it 0))
      (test-equal "a line ending in a newline ends at the next line's start"
        (list 80 1 5 #t #f)
        (list (glyph-row-used row) (display-pos-pos (glyph-row-start row))
              (display-pos-pos (glyph-row-end row))
              (glyph-row-displays-text? row)
              (glyph-row-ends-at-zv? row)))
      (test-equal "the first glyphs are the text, the newline space and fill"
        '(97 98 99 32)
        (map (lambda (i) (%glyph-char (vector-ref (glyph-row-glyphs row) i)))
             '(0 1 2 3))))))

(with-test-buffer "abc"
  (lambda (ed it frame)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "a buffer without a final newline ends its row at ZV"
        (list 4 1 4 #t)
        (list (glyph-row-used row) (display-pos-pos (glyph-row-start row))
              (display-pos-pos (glyph-row-end row)) (glyph-row-ends-at-zv? row)))
      (test-equal "the appended newline space is the last glyph"
        32 (%glyph-char (vector-ref (glyph-row-glyphs row) 3))))))

(with-test-buffer ""
  (lambda (ed it frame)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (test-assert "an empty buffer's row does not display text"
        (not (display-line it 0)))
      (test-equal "the empty row is one space ending at ZV"
        (list 1 1 1 #f #t)
        (list (glyph-row-used row) (display-pos-pos (glyph-row-start row))
              (display-pos-pos (glyph-row-end row)) (glyph-row-displays-text? row)
              (glyph-row-ends-at-zv? row))))))

(with-test-buffer-size "abcdefghijklmnop" 10
  (lambda (ed it frame)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "a wrapped row keeps nine characters and a continuation glyph"
        (list 10 1 10 #t #f 92)
        (list (glyph-row-used row) (display-pos-pos (glyph-row-start row))
              (display-pos-pos (glyph-row-end row)) (glyph-row-continued? row)
              (glyph-row-truncated-on-right? row)
              (%glyph-char (vector-ref (glyph-row-glyphs row) 9)))))))

(with-test-buffer-size "abcdefghijklmnop" 10
  (lambda (ed it frame)
    (set-buffer-local-value! ed 'truncate-lines #t)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "a truncated row ends in the truncation glyph"
        (list 10 1 17 #f #t 36)
        (list (glyph-row-used row) (display-pos-pos (glyph-row-start row))
              (display-pos-pos (glyph-row-end row)) (glyph-row-continued? row)
              (glyph-row-truncated-on-right? row)
              (%glyph-char (vector-ref (glyph-row-glyphs row) 9)))))))


(with-test-buffer "abcdef"
  (lambda (ed it frame)
    (put-text-property 2 4 'display "XY" ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "a display string replaces the text it covers"
        '(97 88 89 100 101 102 32)
        (row-char-list row)))))

(with-test-buffer "abcDEFghi"
  (lambda (ed it frame)
    (put-text-property 4 7 'invisible #t ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "invisible text is skipped"
        '(97 98 99 103 104 105 32)
        (row-char-list row)))))

(with-test-buffer "abcDEFghi"
  (lambda (ed it frame)
    (set-buffer-local-value! ed 'buffer-invisibility-spec '((yes . t)))
    (put-text-property 4 7 'invisible 'yes ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "invisible text with an ellipsis shows three dots"
        '(97 98 99 46 46 46 103 104 105 32)
        (row-char-list row)))))

(with-test-buffer "abc"
  (lambda (ed it frame)
    (put-text-property 2 3 'display '(left-fringe right-arrow) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "a fringe display spec produces no character glyph"
        '(97 99 32)
        (row-char-list row)))))

(with-test-buffer "abc"
  (lambda (ed it frame)
    (put-text-property 2 3 'display '((margin left-margin) "M") ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "a margin display spec puts its string in the margin area"
        (list '(97 99 32) '(77))
        (list (row-char-list row) (row-char-list-area row 0))))))


(with-test-buffer-size "aaaaa bbbbb ccccc" 10
  (lambda (ed it frame)
    (set-buffer-local-value! ed 'word-wrap #t)
    (init-iterator it (frame-selected-window frame)
                   (buffer-beg ed) #f 'default)
    (let ((seen '()))
      (let loop ((n 0))
        (if (= n 3)
            (test-equal "word wrap breaks at the space before the next word"
              '((10 (97 97 97 97 97 32 32 32 32 32) 1 7 #t 7)
                (10 (98 98 98 98 98 32 32 32 32 32) 7 13 #t 13)
                (6 (99 99 99 99 99 32) 13 18 #f 18))
              (reverse seen))
            (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
              (set-it-glyph-row! it row)
              (display-line it 0)
              (set! seen
                    (cons (list (glyph-row-used row)
                                (row-char-list row)
                                (display-pos-pos (glyph-row-start row))
                                (display-pos-pos (glyph-row-end row))
                                (glyph-row-continued? row)
                                (it-charpos it))
                          seen))
              (loop (+ n 1))))))))


(with-test-buffer "abc"
  (lambda (ed it frame)
    (let ((o (make-overlay 1 1)))
      (overlay-put o 'before-string "<")
      (overlay-put o 'after-string ">"))
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "overlay before and after strings display around the text"
        '(60 62 97 98 99 32)
        (row-char-list row)))))

(with-test-buffer "abc"
  (lambda (ed it frame)
    (let ((o (make-overlay 2 3)))
      (overlay-put o 'before-string "[")
      (overlay-put o 'after-string "]"))
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "an overlay's before-string is at its start and after-string at its end"
        '(97 91 98 93 99 32)
        (row-char-list row)))))

(with-test-buffer "x"
  (lambda (ed it frame)
    (let ((o1 (make-overlay 1 1)) (o2 (make-overlay 1 1)))
      (overlay-put o1 'priority 10)
      (overlay-put o1 'before-string "A")
      (overlay-put o2 'priority 1)
      (overlay-put o2 'before-string "B"))
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "before-strings sort by increasing overlay priority"
        '(66 65 120 32)
        (row-char-list row)))))

(with-test-buffer "x"
  (lambda (ed it frame)
    (let ((o1 (make-overlay 1 1)) (o2 (make-overlay 1 1)))
      (overlay-put o1 'priority 10)
      (overlay-put o1 'after-string "a")
      (overlay-put o2 'priority 1)
      (overlay-put o2 'after-string "b"))
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "after-strings sort by decreasing overlay priority"
        '(97 98 120 32)
        (row-char-list row)))))

(with-test-buffer "abcDEFghi"
  (lambda (ed it frame)
    (put-text-property 4 7 'invisible #t ed)
    (let ((o (make-overlay 4 4)))
      (overlay-put o 'before-string "<"))
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "a before-string at hidden text is still shown"
        '(97 98 99 60 103 104 105 32)
        (row-char-list row)))))


(with-test-buffer "ab"
  (lambda (ed it frame)
    (put-text-property
     2 3 'display (concat (propertize "X" 'face 'bold) "Y") ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f))
          (default-token (lookup-face *test-display*
                                      (merge-face-ref
                                       'default (face-attributes-empty))))
          (bold-token (lookup-face *test-display*
                                   (merge-face-ref
                                    'bold
                                    (merge-face-ref
                                     'default (face-attributes-empty))))))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "a display string's face property is merged per character"
        (list default-token bold-token default-token default-token)
        (map (lambda (i) (glyph-face-id (vector-ref (glyph-row-glyphs row) i)))
             '(0 1 2 3))))))

(with-test-buffer "a"
  (lambda (ed it frame)
    (let ((o (make-overlay 1 1)))
      (overlay-put o 'before-string (propertize "Z" 'face 'bold)))
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f))
          (default-token (lookup-face *test-display*
                                      (merge-face-ref
                                       'default (face-attributes-empty))))
          (bold-token (lookup-face *test-display*
                                   (merge-face-ref
                                    'bold
                                    (merge-face-ref
                                     'default (face-attributes-empty))))))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "an overlay string's face property is merged"
        (list bold-token default-token default-token)
        (map (lambda (i) (glyph-face-id (vector-ref (glyph-row-glyphs row) i)))
             '(0 1 2))))))


(with-test-buffer "a"
  (lambda (ed it frame)
    (put-text-property 1 2 'display '(space :width 3) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "(space :width 3) makes three blank cells on a terminal"
        '(32 32 32 32)
        (row-char-list row)))))

(with-test-buffer "ab"
  (lambda (ed it frame)
    (put-text-property 2 3 'display '(space :align-to 5) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "(space :align-to 5) pads from the current x to column five"
        '(97 32 32 32 32 32)
        (row-char-list row)))))

(with-test-buffer "abc"
  (lambda (ed it frame)
    (put-text-property 2 3 'display '(space :relative-width 2) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "(space :relative-width 2) is twice the covered character"
        '(97 32 32 99 32)
        (row-char-list row)))))


(with-test-buffer "ab"
  (lambda (ed it frame)
    (put-text-property 1 2 'display '(min-width (5)) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "min-width pads the covered run to five columns"
        '(97 32 32 32 32 98 32)
        (row-char-list row)))))

(with-test-buffer "abc"
  (lambda (ed it frame)
    (put-text-property 1 3 'display '(min-width (5)) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "min-width measures the whole run and pads to five"
        '(97 98 32 32 32 99 32)
        (row-char-list row)))))

(with-test-buffer "ab"
  (lambda (ed it frame)
    (put-text-property
     1 2 'display (cons 'when (cons '(= position 1) "X")) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "(when FORM . VALUE) evaluates a true form and replaces"
        '(88 98 32)
        (row-char-list row)))))

(with-test-buffer "ab"
  (lambda (ed it frame)
    (put-text-property
     1 2 'display (cons 'when (cons '(= position 99) "X")) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "(when FORM . VALUE) displays the text when FORM is nil"
        '(97 98 32)
        (row-char-list row)))))

(with-test-buffer "ab"
  (lambda (ed it frame)
    (put-text-property 1 2 'display (cons 'when (cons #t "Q")) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "a literal t in (when t . VALUE) needs no evaluation"
        '(81 98 32)
        (row-char-list row)))))

(with-test-buffer "ab"
  (lambda (ed it frame)
    (put-text-property
     1 2 'display
     (list 'disable-eval (cons 'when (cons '(= position 1) "X"))) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "(disable-eval (when ...)) does not evaluate the form"
        '(97 98 32)
        (row-char-list row)))))

(with-test-buffer "ab"
  (lambda (ed it frame)
    (put-text-property
     2 3 'display (cons 'when (cons '(= buffer-position 2) "Z")) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "when's buffer-position is the buffer position of the property"
        '(97 90 32)
        (row-char-list row)))))

(with-test-buffer "ab"
  (lambda (ed it frame)
    (put-text-property 1 2 'display (list 'slice 0 0 2 2) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "a slice display spec does not replace the text"
        '(97 98 32)
        (row-char-list row)))))

(with-gui-test-buffer "ab"
  (lambda (ed it frame display)
    (put-text-property 1 2 'display '(height 2) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "height 2 realizes a face twice the default height"
        (lookup-face display '(:height 2))
        (glyph-face-id (vector-ref (glyph-row-glyphs row) 0))))))

(with-gui-test-buffer "a"
  (lambda (ed it frame display)
    (put-text-property 1 2 'face '(:height 10) ed)
    (put-text-property 1 2 'display '(height (- 1)) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "(height (- 1)) makes a half-point-smaller face"
        (lookup-face display '(:height 5))
        (glyph-face-id (vector-ref (glyph-row-glyphs row) 0))))))

(with-gui-test-buffer "a"
  (lambda (ed it frame display)
    (put-text-property 1 2 'display (list 'height (lambda (h) (+ h 3))) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "a function-valued height gets the current face height"
        (lookup-face display '(:height 4))
        (glyph-face-id (vector-ref (glyph-row-glyphs row) 0))))))

(with-gui-test-buffer "a"
  (lambda (ed it frame display)
    (put-text-property 1 2 'display (list 'height '(+ height 2)) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "an evaluated height form sees height bound to the face's"
        (lookup-face display '(:height 3))
        (glyph-face-id (vector-ref (glyph-row-glyphs row) 0))))))

(with-gui-test-buffer "a b"
  (lambda (ed it frame display)
    (put-text-property 2 3 'display '(space-width 3) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "space-width scales the space glyph"
        '(1 3 1)
        (map (lambda (i)
               (glyph-pixel-width
                (vector-ref (glyph-row-glyphs row) i)))
             '(0 1 2))))))

(with-gui-test-buffer "ab"
  (lambda (ed it frame display)
    (put-text-property 2 3 'display '(raise 1) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "raise sets the glyph's voffset"
        '(0 -1)
        (map (lambda (i)
               (glyph-voffset
                (vector-ref (glyph-row-glyphs row) i)))
             '(0 1))))))

(with-test-buffer "a"
  (lambda (ed it frame)
    (put-text-property 1 2 'display '(space :width (+ 2 3)) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "a (+ N M) width expression adds its operands"
        '(32 32 32 32 32 32)
        (row-char-list row)))))

(with-test-buffer "ab"
  (lambda (ed it frame)
    (put-text-property 1 3 'line-prefix "> " ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "a line-prefix property is prepended to the line"
        '(62 32 97 98 32)
        (row-char-list row)))))

(with-test-buffer "ab"
  (lambda (ed it frame)
    (set-buffer-local-value! ed 'line-prefix "# ")
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "the buffer-local line-prefix variable is used"
        '(35 32 97 98 32)
        (row-char-list row)))))

(with-test-buffer "ab"
  (lambda (ed it frame)
    (put-text-property 1 3 'line-prefix '(space :width 2) ed)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "a (space ...) line-prefix is a stretch prefix"
        '(32 32 97 98 32)
        (row-char-list row)))))

(with-test-buffer-size "abcdefghijklmnop" 10
  (lambda (ed it frame)
    (put-text-property 1 17 'wrap-prefix "> " ed)
    (let ((rows '()))
      (let loop ((n 0))
        (if (= n 2)
            (test-equal "wrap-prefix is prepended to the continuation row"
              '((97 98 99 100 101 102 103 104 105 92)
                (62 32 106 107 108 109 110 111 112 32))
              (map row-char-list (reverse rows)))
            (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
              (set-it-glyph-row! it row)
              (display-line it 0)
              (set! rows (cons row rows))
              (loop (+ n 1))))))))

(with-test-buffer "xyz"
  (lambda (ed it frame)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (test-equal "display-string displays a string into the row and returns columns"
        3
        (display-string #f "abc" #f 0 0 it 0 0 0 1))
      (test-equal "display-string's glyphs are its characters"
        '(97 98 99)
        (row-char-list row)))))

(with-test-buffer "xyz"
  (lambda (ed it frame)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (test-equal "display-string pads to field-width with spaces"
        (list 5 '(97 98 99 32 32))
        (list (display-string #f "abc" #f 0 0 it 5 0 0 1)
              (row-char-list row))))))

(with-test-buffer "xyz"
  (lambda (ed it frame)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (test-equal "display-string's precision limits characters"
        (list 2 '(97 98))
        (list (display-string #f "abcdef" #f 0 0 it 0 2 0 1)
              (row-char-list row))))))

(with-test-buffer "xyz"
  (lambda (ed it frame)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (test-equal "insert-left-trunc-glyphs overwrites the first glyph with the truncation glyph"
        '(36 98 99)
        (begin
          (display-string #f "abc" #f 0 0 it 0 0 0 1)
          (insert-left-trunc-glyphs it)
          (row-char-list row))))))

(with-test-buffer "xyz"
  (lambda (ed it frame)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (test-equal "display-string stops at max_x and cuts the row there"
        (list 2 '(97 98))
        (list (display-string #f "abcdef" #f 0 0 it 0 0 2 1)
              (row-char-list row))))))

(with-test-buffer "xyz"
  (lambda (ed it frame)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (set-it-glyph-row! it row)
      (pad-mode-line it #t)
      (test-equal "pad-mode-line appends a dash in the base face"
        '(45)
        (row-char-list row)))))

(with-test-buffer "abc"
  (lambda (ed it frame)
    (test-equal "move_it reaches a buffer position without producing glyphs"
      (list move-pos-match-or-zv 2 1 1 98 it-character)
      (let ((r (move-it-in-display-line-to it 2 -1 move-to-pos)))
        (list r (it-charpos it) (it-current-x it) (it-hpos it)
              (it-c it) (it-what it))))))

(with-test-buffer "abcd"
  (lambda (ed it frame)
    (test-equal "move_it stops at the requested x position"
      (list move-x-reached 3 2 2 99)
      (let ((r (move-it-in-display-line-to it 10 2 move-to-x)))
        (list r (it-charpos it) (it-current-x it) (it-hpos it) (it-c it))))
    (test-equal "move_it_in_display_line is the same without word-wrap"
      (list move-x-reached 3 2 2 99)
      (let ((it2 (make-it)))
        (init-iterator it2 (frame-selected-window frame) 1 #f 'default)
        (move-it-in-display-line it2 10 2 move-to-x)
        (list move-x-reached (it-charpos it2) (it-current-x it2)
              (it-hpos it2) (it-c it2))))))

(with-test-buffer "ab\ncd"
  (lambda (ed it frame)
    (test-equal "move_it stops at the end of a display line"
      (list move-newline-or-cr 3 2 2 10)
      (let ((r (move-it-in-display-line-to it 10 -1 move-to-pos)))
        (list r (it-charpos it) (it-current-x it) (it-hpos it) (it-c it))))))

(with-test-buffer-size "abcdefghijklmnop" 10
  (lambda (ed it frame)
    (test-equal "move_it reports MOVE_LINE_CONTINUED at the right edge"
      (list move-line-continued 10 9 9 106)
      (let ((r (move-it-in-display-line-to it 20 -1 move-to-pos)))
        (list r (it-charpos it) (it-current-x it) (it-hpos it) (it-c it))))))

(with-test-buffer "xyz"
  (lambda (ed it frame)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) #f row 'default)
      (set-it-first-visible-x! it 2)
      (test-equal "display-string skips hscrolled-out glyphs through move_it"
        (list 4 '(36 100 101 102))
        (list (display-string #f "abcdef" #f 0 0 it 0 0 0 1)
              (row-char-list row))))))

(with-test-buffer-size "abcdefghijklmnop" 10
  (lambda (ed it frame)
    (set-buffer-local-value! ed 'truncate-lines #t)
    (init-iterator it (frame-selected-window frame) 1 #f 'default)
    (test-equal "move_it reports MOVE_LINE_TRUNCATED at a truncated edge"
      (list move-line-truncated 10 9 9 106)
      (let ((r (move-it-in-display-line-to it 20 -1 move-to-pos)))
        (list r (it-charpos it) (it-current-x it) (it-hpos it) (it-c it))))))

(with-test-buffer-size "aaaaa bbbbb ccccc" 10
  (lambda (ed it frame)
    (set-buffer-local-value! ed 'word-wrap #t)
    (init-iterator it (frame-selected-window frame) 1 #f 'default)
    (test-equal "move_it_in_display_line backs up to the word-wrap point for TO_X"
      '(6 5 5 32)
      (begin
        (move-it-in-display-line it 100 8 (logior move-to-x move-to-pos))
        (list (it-charpos it) (it-current-x it) (it-hpos it) (it-c it))))))

(with-test-buffer-size "abcdefghij" 10
  (lambda (ed it frame)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (set!%window-hscroll (frame-selected-window frame) 2)
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "display_line skips hscrolled glyphs and marks the left truncation"
        (list 9 1 11 #t #f #f 11
              '(36 100 101 102 103 104 105 106 32))
        (list (glyph-row-used row) (display-pos-pos (glyph-row-start row)) (display-pos-pos (glyph-row-end row))
              (glyph-row-truncated-on-left? row)
              (glyph-row-truncated-on-right? row)
              (glyph-row-continued? row) (it-charpos it)
              (row-char-list row))))))

(with-test-buffer "ab\ncd"
  (lambda (ed it frame)
    (test-equal "move_it_past_eol moves over the newline to the next line"
      (list 4 99)
      (begin
        (move-it-past-eol it)
        (get-next-display-element it)
        (list (it-charpos it) (it-c it))))))

(with-test-buffer "abcdef"
  (lambda (ed it frame)
    (test-equal "move_it_to stops at a buffer position and answers the line width"
      (list 2 3 2 2 99 0 0)
      (list (move-it-to it 3 -1 -1 -1 move-to-pos)
            (it-charpos it) (it-current-x it) (it-hpos it) (it-c it)
            (it-vpos it) (it-current-y it)))))

(with-test-buffer "ab\ncd\n"
  (lambda (ed it frame)
    (test-equal "move_it_to by vpos reaches the start of the next screen line"
      (list 2 4 0 0 1 1)
      (list (move-it-to it -1 -1 -1 1 move-to-vpos)
            (it-charpos it) (it-current-x it) (it-hpos it)
            (it-vpos it) (it-current-y it)))))

(with-test-buffer "ab\ncd\n"
  (lambda (ed it frame)
    (test-equal "move_it_to crosses a newline to reach a later position"
      (list 2 6 2 2 10 1 1)
      (list (move-it-to it 6 -1 -1 -1 move-to-pos)
            (it-charpos it) (it-current-x it) (it-hpos it) (it-c it)
            (it-vpos it) (it-current-y it)))))

(with-test-buffer "ab\ncd\nef"
  (lambda (ed it frame)
    (test-equal "back_to_previous_line_start walks to each previous line start"
      (list 4 1)
      (begin
        (set-it-charpos! it 7)
        (back-to-previous-line-start it)
        (let ((first (it-charpos it)))
          (back-to-previous-line-start it)
          (list first (it-charpos it)))))))

(with-test-buffer "ab\ncd\nef"
  (lambda (ed it frame)
    (set-it-charpos! it 7)
    (back-to-previous-visible-line-start it)
    (test-equal "back_to_previous_visible_line_start stops at the previous line"
      4 (it-charpos it))))

(with-test-buffer "ab\ncd\nef"
  (lambda (ed it frame)
    (set-it-charpos! it 7)
    (put-text-property 3 4 'invisible #t)
    (back-to-previous-visible-line-start it)
    (test-equal "back_to_previous_visible_line_start skips an invisible newline"
      1 (it-charpos it))))

(with-test-buffer "ab\ncd\nef"
  (lambda (ed it frame)
    (set-it-charpos! it 7)
    (reseat-at-previous-visible-line-start it)
    (test-equal "reseat_at_previous_visible_line_start reseats at the line start"
      (list 4 0 0)
      (list (it-charpos it) (it-current-x it) (it-hpos it)))))

(with-test-buffer "ab\ncd\nef"
  (lambda (ed it frame)
    (test-equal "default-line-pixel-height is the frame line height"
      1 (default-line-pixel-height (frame-selected-window frame)))
    (test-equal "line-bottom-y measures the current line and advances the iterator"
      (list 1 4 1 1)
      (begin
        ;; `last_height` is the C's file static too; reset it the way
        ;; `move_it_by_lines(it, 0)` does.
        (move-it-by-lines it 0)
        (let ((r (line-bottom-y it)))
          (list r (it-charpos it) (it-vpos it)
                (it-current-y it)))))))

(with-test-buffer "ab\ncd\nef"
  (lambda (ed it frame)
    (move-it-by-lines it 1)
    (test-equal "move_it_by_lines moves down to the next screen line"
      (list 4 0 0 1 1)
      (list (it-charpos it) (it-current-x it) (it-hpos it)
            (it-vpos it) (it-current-y it)))))

(with-test-buffer "ab\ncd\nef"
  (lambda (ed it frame)
    (set-it-charpos! it 4)
    (move-it-by-lines it -1)
    (test-equal "move_it_by_lines moves back to the previous screen line"
      ;; The iterator began at pos 4 with vpos 0; move_it_by_lines's
      ;; backward path keeps the C's absolute vpos/current_y bookkeeping.
      (list 1 0 0 1 1)
      (list (it-charpos it) (it-current-x it) (it-hpos it)
            (it-vpos it) (it-current-y it)))))

(with-test-buffer "ab\ncd\nef"
  (lambda (ed it frame)
    (set-it-charpos! it 4)
    (move-it-by-lines it 0)
    (test-equal "move_it_by_lines 0 goes to the start of the screen line"
      (list 4 0 0 1 1)
      (list (it-charpos it) (it-current-x it) (it-hpos it)
            (it-vpos it) (it-current-y it)))))

(with-test-buffer "ab\ncd\nef"
  (lambda (ed it frame)
    (set-it-charpos! it 4)
    (move-it-vertically it 1)
    (test-equal "move_it_vertically moves forward one pixel line"
      (list 7 0 0 1 1)
      (list (it-charpos it) (it-current-x it) (it-hpos it)
            (it-vpos it) (it-current-y it)))))

(with-test-buffer "ab\ncd\nef"
  (lambda (ed it frame)
    (set-it-charpos! it 4)
    (move-it-vertically it -1)
    (test-equal "move_it_vertically moves back one pixel line"
      (list 1 0 0 0 0)
      (list (it-charpos it) (it-current-x it) (it-hpos it)
            (it-vpos it) (it-current-y it)))))

(with-test-buffer "ab\ncd\nef"
  (lambda (ed it frame)
    (let ((it2 (make-it)))
      (start-display it2 (frame-selected-window frame) 1)
      (test-equal "start_display at a line start starts at that position"
        (list 1 0 0 0 0)
        (list (it-charpos it2) (it-current-x it2) (it-hpos it2)
              (it-vpos it2) (it-current-y it2))))))

(with-test-buffer "ab\ncd\nef"
  (lambda (ed it frame)
    (let ((it2 (make-it)))
      (start-display it2 (frame-selected-window frame) 2)
      (test-equal "start_display positions mid-line at the requested character"
        (list 2 0 0 0 0)
        (list (it-charpos it2) (it-current-x it2) (it-hpos it2)
              (it-vpos it2) (it-current-y it2))))))

(with-test-buffer "ab\ncd\nef"
  (lambda (ed it frame)
    (test-equal "partial-line-height is zero when every line fits"
      0 (partial-line-height it))))

(with-test-buffer "ab\ncd"
  (lambda (ed it frame)
    (test-equal "fast_move_it_horizontally stops at the requested x"
      (list move-x-reached 2)
      (list (fast-move-it-horizontally it 1) (it-charpos it)))
    (let ((it2 (make-it)))
      (init-iterator it2 (frame-selected-window frame) 1 #f 'default)
      (test-equal "fast_move_it_horizontally stops on the newline"
        (list move-newline-or-cr 3)
        (list (fast-move-it-horizontally it2 10) (it-charpos it2))))))

(with-test-buffer "\x01A"
  (lambda (ed it frame)
    (test-assert "in_display_vector_p is false outside a display vector"
      (not (in-display-vector-p it)))
    (get-next-display-element it)
    (test-assert "in_display_vector_p is false at the display vector's first glyph"
      (not (in-display-vector-p it)))
    (set-iterator-to-next it #t)
    (test-assert "in_display_vector_p is true inside the display vector"
      (in-display-vector-p it))))

(with-test-buffer "abc"
  (lambda (ed it frame)
    (test-equal "string-from-display-spec returns a string spec as itself"
      "abc" (string-from-display-spec "abc"))
    (test-equal "string-from-display-spec picks the first string in a vector"
      "first" (string-from-display-spec #("first" :face bold)))
    (test-equal "string-from-display-spec picks the first string in a list"
      "head" (string-from-display-spec '("head" :face bold)))
    (test-equal "string-from-display-spec leaves a non-string vector alone"
      #(1 2) (string-from-display-spec #(1 2)))))

(with-test-buffer "abc"
  (lambda (ed it frame)
    (let ((w (frame-selected-window frame)))
      (set!%window-hscroll w 10)
      (test-equal "window-hscroll-limited keeps an ordinary hscroll"
        10 (window-hscroll-limited w frame))
      (let ((expected (- (quotient (- #x7fffffff (window-box-width w))
                                   (frame-char-width frame))
                         1)))
        (set!%window-hscroll w 3000000000)
        (test-equal "window-hscroll-limited clamps an enormous hscroll"
          expected (window-hscroll-limited w frame))
        (set!%window-hscroll w 0)))))

(with-test-buffer "abc"
  (lambda (ed it frame)
    (let ((it2 (make-it)))
      (test-equal "init_from_display_pos starts at a plain buffer position"
        (list #t 2 get-from-buffer)
        (let ((ok (init-from-display-pos it2 (frame-selected-window frame)
                                         (make-display-pos 2 -1 -1 -1))))
          (list ok (it-charpos it2) (it-method it2)))))))

(with-test-buffer "\x01A"
  (lambda (ed it frame)
    (let ((it2 (make-it)))
      (test-equal "init_from_display_pos restores a display-vector index"
        #t
        (init-from-display-pos it2 (frame-selected-window frame)
                               (make-display-pos 1 -1 -1 1)))
      (test-equal "the restored display-vector position yields the second glyph"
        65
        (begin (get-next-display-element it2) (it-c it2))))))

(with-test-buffer "abc\ndef"
  (lambda (ed it frame)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "a built row's start and end are display positions"
        (list 1 5)
        (list (display-pos-pos (glyph-row-start row))
              (display-pos-pos (glyph-row-end row))))
      (let ((it2 (make-it)))
        (init-to-row-start it2 (frame-selected-window frame) row)
        (test-equal "init-to-row-start starts at the row's start position"
          (list 1 get-from-buffer 0 1)
          (list (it-charpos it2) (it-method it2)
                (it-continuation-lines-width it2)
                (display-pos-pos (it-start it2))))
        (test-equal "the restored iterator yields the row's first character"
          97 (begin (get-next-display-element it2) (it-c it2))))
      (let ((it3 (make-it)))
        (test-equal "init-to-row-end succeeds at a row ending on a newline"
          #t (init-to-row-end it3 (frame-selected-window frame) row))
        (test-equal "init-to-row-end starts at the row's end position"
          (list 5 get-from-buffer)
          (list (it-charpos it3) (it-method it3)))
        (test-equal "the iterator at the row end yields the next line's character"
          100 (begin (get-next-display-element it3) (it-c it3)))))))

(with-test-buffer "\x01A"
  (lambda (ed it frame)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (set-glyph-row-start! row (make-display-pos 1 -1 -1 1))
      (let ((it2 (make-it)))
        (init-to-row-start it2 (frame-selected-window frame) row)
        (get-next-display-element it2)
        (test-equal "init-to-row-start restores a display-vector index from the row start"
          65 (it-c it2))))))

(with-test-buffer-size "abcdefghijklmnop" 10
  (lambda (ed it frame)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-assert "the row is continued" (glyph-row-continued? row))
      (let ((it2 (make-it)))
        (init-to-row-end it2 (frame-selected-window frame) row)
        (test-equal "init-to-row-end adds the continued row's pixel width"
          (+ (glyph-row-continuation-lines-width row)
             (glyph-row-pixel-width row))
          (it-continuation-lines-width it2))))))

(with-test-buffer "abc\ndef\n"
  (lambda (ed it frame)
    (let ((w (frame-selected-window frame)))
      (test-equal "pos_visible_p gives coordinates and row geometry for visible text"
        '((0 0 0 0 1 0) (2 0 0 0 1 0) (0 1 0 0 1 1))
        (list (pos-visible-p w 1) (pos-visible-p w 3) (pos-visible-p w 5)))
      (test-equal "pos_visible_p with charpos -1 (POS t) stops at the end row"
        '(0 2 0 0 0 2)
        (pos-visible-p w -1)))))

(with-test-buffer (let loop ((i 1) (s ""))
                    (if (> i 40)
                        s
                        (loop (+ i 1) (string-append s "x\n"))))
  (lambda (ed it frame)
    (let ((w (frame-selected-window frame)))
      (test-equal "the first position of the last visible row is visible"
        '(0 21 0 0 1 21)
        (pos-visible-p w 43))
      (test-equal "a position below the last visible row is not visible"
        #f
        (pos-visible-p w 45)))))

(with-test-buffer "abc\ndef\nghi\n"
  (lambda (ed it frame)
    (let ((w (frame-selected-window frame)))
      (set-window-start w 5)
      (test-equal "pos_visible_p hides positions before the window start"
        (list #f #f '(0 0 0 0 1 0))
        (list (pos-visible-p w 1) (pos-visible-p w 4)
              (pos-visible-p w 5)))
      (test-equal "a position on a later visible line is visible"
        '(0 1 0 0 1 1)
        (pos-visible-p w 9)))))

(with-test-buffer "abcdef"
  (lambda (ed it frame)
    (put-text-property 3 5 'display "XY" ed)
    (let ((w (frame-selected-window frame)))
      (test-equal "pos_visible_p measures positions through a display string"
        '((0 0 0 0 1 0) (1 0 0 0 1 0) (2 0 0 0 1 0)
          (4 0 0 0 1 0) (4 0 0 0 1 0) (5 0 0 0 1 0))
        (map (lambda (p) (pos-visible-p w p)) '(1 2 3 4 5 6))))))

(with-test-buffer "\x01A"
  (lambda (ed it frame)
    (let ((w (frame-selected-window frame)))
      (test-equal "pos_visible_p sees a control character through its display vector"
        '((0 0 0 0 1 0) (2 0 0 0 1 0))
        (list (pos-visible-p w 1) (pos-visible-p w 2))))))

(with-test-buffer "abc"
  (lambda (ed it frame)
    (let ((o (make-overlay 2 2)))
      (overlay-put o 'before-string "XYZ"))
    (let ((w (frame-selected-window frame)))
      (test-equal "pos_visible_p places positions after an overlay before-string"
        '((0 0 0 0 1 0) (4 0 0 0 1 0) (5 0 0 0 1 0) (6 0 0 0 1 0))
        (map (lambda (p) (pos-visible-p w p)) '(1 2 3 4))))))

(with-test-buffer "0123456789abcdefghijklmnopqrstuvwxyz"
  (lambda (ed it frame)
    (let ((w (frame-selected-window frame))
          (row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (set!buffer-auto-hscroll-mode ed 'current-line)
      (set!%window-hscroll w 10)
      (init-iterator it w 1 row 'default)
      (display-line it 0)
      (test-equal "current-line auto-hscroll shifts the cursor's line by x_incr"
        (list '(36 98 99 100) #t '(0 79))
        (list (map (lambda (i) (%glyph-char (vector-ref (glyph-row-glyphs row) i)))
                   '(0 1 2 3))
              (glyph-row-truncated-on-left? row)
              (list (it-first-visible-x it) (it-last-visible-x it))))
      (test-equal "hscrolling_current_line_p is true for the mode and unsuspended"
        #t (hscrolling-current-line? w))
      (set!%window-suspend-auto-hscroll? w #t)
      (test-equal "hscrolling_current_line_p is false when suspended"
        #f (hscrolling-current-line? w)))))

(with-test-buffer "0123456789abcdefghijklmnopqrstuvwxyz"
  (lambda (ed it frame)
    (let ((w (frame-selected-window frame))
          (row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (set!buffer-auto-hscroll-mode ed 'current-line)
      (set!%window-hscroll w 10)
      (init-iterator it w 1 row 'default)
      (display-line it 1)
      (test-equal "a non-current line is not shifted by x_incr"
        (list '(48 49 50 51) #f '(0 79))
        (list (map (lambda (i) (%glyph-char (vector-ref (glyph-row-glyphs row) i)))
                   '(0 1 2 3))
              (glyph-row-truncated-on-left? row)
              (list (it-first-visible-x it) (it-last-visible-x it)))))))

(with-test-buffer "0123456789abcdefghijklmnopqrstuvwxyz"
  (lambda (ed it frame)
    (let ((w (frame-selected-window frame))
          (row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (set!buffer-auto-hscroll-mode ed 'current-line)
      (set!%window-hscroll w 10)
      (set!%window-min-hscroll w 5)
      (init-iterator it w 1 row 'default)
      (display-line it 1)
      (test-equal "min_hscroll bounds the hscroll of a non-current line"
        (list '(36 54 55 56) #t '(5 84))
        (list (map (lambda (i) (%glyph-char (vector-ref (glyph-row-glyphs row) i)))
                   '(0 1 2 3))
              (glyph-row-truncated-on-left? row)
              (list (it-first-visible-x it) (it-last-visible-x it)))))))

(with-test-buffer ""
  (lambda (ed it frame)
    (set-buffer-local-value! ed 'indicate-empty-lines #t)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "an empty row past the buffer's text gets the empty-line flag"
        #t (glyph-row-indicate-empty-line? row)))))

(test-end "schemacs_editor_display_iterator")
