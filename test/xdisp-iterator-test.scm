(import (scheme base)
        (only (srfi 64) test-begin test-end test-equal test-assert)
        (only (oop goops) make)
        (only (schemacs dispnew) current-display)
        (only (schemacs test-display) <test-display>)
        (only (schemacs frame)
              *current-frame* *current-buffer* *echo-area-buffer*
              *default-frame-alist* *frame-list* new-frame frame-selected-window)
        (only (schemacs buffer) allocate-buffer with-current-buffer buffer-beg
              buffer-z)
        (only (schemacs editfns) insert)
        (only (schemacs textprop) put-text-property)
        (only (schemacs glyph) make-glyph-row glyph-row-used glyph-row-glyphs
              %glyph-char glyph-pixel-width glyph-padding?)
        (only (schemacs xdisp)
              make-it init-iterator get-next-display-element
              set-iterator-to-next reseat reseat-1 it-push! it-pop!
              it-charpos set-it-charpos! it-what it-c it-len it-char-to-display
              it-face-id it-method it-sp it-position it-string
              it-stop-charpos it-line-wrap it-first-visible-x
              it-last-visible-x it-at-end? it-at-end-of-line? it-nglyphs
              it-current-x it-pixel-width it-ascent it-descent
              produce-glyphs append-glyph
              it-character it-eob window-wrap truncate))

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

(test-end "schemacs_editor_display_iterator")
