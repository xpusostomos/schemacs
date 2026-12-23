(import (scheme base)
        (only (srfi 64) test-begin test-end test-equal test-assert)
        (only (oop goops) make)
        (only (schemacs dispnew) current-display lookup-face)
        (only (schemacs test-display) <test-display>)
        (only (schemacs frame)
              *current-frame* *current-buffer* *echo-area-buffer*
              *default-frame-alist* *frame-list* new-frame frame-selected-window)
        (only (schemacs buffer) allocate-buffer with-current-buffer buffer-beg
              buffer-z set-buffer-local-value! make-overlay overlay-put)
        (only (schemacs editfns) insert propertize)
        (only (schemacs fns) concat)
        (only (schemacs xfaces) merge-face-ref face-attributes-empty)
        (only (schemacs textprop) put-text-property)
        (only (schemacs glyph) make-glyph-row glyph-row-used glyph-row-glyphs
              glyph-row-start glyph-row-end glyph-row-minpos glyph-row-maxpos
              glyph-row-continued? glyph-row-truncated-on-right?
              glyph-row-displays-text? glyph-row-ends-at-zv?
              glyph-row-left-user-fringe-bitmap
              glyph-face-id
              %glyph-char glyph-pixel-width glyph-padding?)
        (only (schemacs xdisp)
              make-it init-iterator get-next-display-element
              set-iterator-to-next reseat reseat-1 it-push! it-pop!
              it-charpos set-it-charpos! it-what it-c it-len it-char-to-display
              it-face-id it-method it-sp it-position it-string
              it-stop-charpos it-line-wrap it-first-visible-x
              it-last-visible-x it-at-end? it-at-end-of-line? it-nglyphs
              it-current-x it-pixel-width it-ascent it-descent
              produce-glyphs append-glyph display-line
              it-character it-eob window-wrap word-wrap truncate
              set-it-glyph-row!))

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
        (list 79 1 5 #t #f)
        (list (glyph-row-used row) (glyph-row-start row)
              (glyph-row-end row)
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
        (list (glyph-row-used row) (glyph-row-start row)
              (glyph-row-end row) (glyph-row-ends-at-zv? row)))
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
        (list (glyph-row-used row) (glyph-row-start row)
              (glyph-row-end row) (glyph-row-displays-text? row)
              (glyph-row-ends-at-zv? row))))))

(with-test-buffer-size "abcdefghijklmnop" 10
  (lambda (ed it frame)
    (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
      (init-iterator it (frame-selected-window frame) 1 row 'default)
      (display-line it 0)
      (test-equal "a wrapped row keeps nine characters and a continuation glyph"
        (list 10 1 10 #t #f 92)
        (list (glyph-row-used row) (glyph-row-start row)
              (glyph-row-end row) (glyph-row-continued? row)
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
        (list (glyph-row-used row) (glyph-row-start row)
              (glyph-row-end row) (glyph-row-continued? row)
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
              '((9 (97 97 97 97 97 32 32 32 32) 1 7 #t 7)
                (9 (98 98 98 98 98 32 32 32 32) 7 13 #t 13)
                (6 (99 99 99 99 99 32) 13 18 #f 18))
              (reverse seen))
            (let ((row (make-glyph-row (vector) 0 0 0 0 0 0 1 1 #f)))
              (set-it-glyph-row! it row)
              (display-line it 0)
              (set! seen
                    (cons (list (glyph-row-used row)
                                (row-char-list row)
                                (glyph-row-start row)
                                (glyph-row-end row)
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

(test-end "schemacs_editor_display_iterator")
