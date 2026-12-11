;; Tests for isearch's hidden-text filter - the part of `(schemacs
;; isearch)' that `search-invisible' governs.
;;
;; Every expectation is Emacs 31.1's answer for the same buffer,
;; measured with `emacs -Q --batch':
;;
;;   (with-temp-buffer (insert "abcXXXdef")
;;     (put-text-property 4 7 'invisible t)
;;     (isearch-range-invisible 4 7))     -> t
;;
;; and the overlay cases below, where `search-invisible' is `open' and
;; the overlay carries `isearch-open-invisible'.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (guile) parameterize)
 (only (schemacs buffer) allocate-buffer *current-buffer* current-buffer
       with-current-buffer make-overlay overlay-put overlay-get
       delete-overlay)
 (only (schemacs editfns) insert)
 (only (schemacs textprop) put-text-property)
 (only (schemacs isearch)
       isearch-range-invisible search-invisible isearch-opened-overlays
       isearch-hidden))

(test-begin "schemacs_editor_isearch_hidden")

(define (with-text-buffer thunk)
  (let ((b (allocate-buffer)))
    (parameterize ((*current-buffer* b))
      (with-current-buffer b
        (insert "abcXXXdef")
        (put-text-property 4 7 'invisible #t)
        (thunk)))))

(with-text-buffer
 (lambda ()
   (test-equal "a wholly invisible range is invisible to isearch"
     #t (isearch-range-invisible 4 7))
   (test-equal "visible text is not"
     #f (isearch-range-invisible 1 3))
   (test-equal "a range reaching outside the hidden run is not"
     #f (isearch-range-invisible 1 7))
   (test-equal "with search-invisible t the hidden run is still reported"
     #t (parameterize ((search-invisible #t))
          (isearch-range-invisible 4 7)))))

;; An overlay whose `invisible' is t and which carries
;; `isearch-open-invisible' can be opened temporarily, which is what
;; `search-invisible' = `open' does.
(let ((b (allocate-buffer)))
  (parameterize ((*current-buffer* b) (search-invisible 'open))
    (with-current-buffer b
      (insert "abcXXXdef")
      (let ((o (make-overlay 4 7)))
        (overlay-put o 'invisible #t)
        (overlay-put o 'isearch-open-invisible (lambda (ov) #f))
        (test-equal "an openable overlay makes the range visible"
          #f (isearch-range-invisible 4 7))
        (test-equal "and it is collected"
          #t (and (= 1 (length isearch-opened-overlays))
                  (eq? (car isearch-opened-overlays) o)))
        (test-equal "the overlay's invisible property is cleared"
          #f (overlay-get o 'invisible))
        (delete-overlay o)))))

;; The same overlay without `isearch-open-invisible' cannot be opened.
(let ((b (allocate-buffer)))
  (parameterize ((*current-buffer* b) (search-invisible 'open))
    (with-current-buffer b
      (insert "abcXXXdef")
      (let ((o (make-overlay 4 7)))
        (overlay-put o 'invisible #t)
        (test-equal "an overlay that cannot be opened is invisible"
          #t (isearch-range-invisible 4 7))
        (delete-overlay o)))))

;; `search-invisible` = `can-be-opened' collects nothing and answers
;; invisible all the same.
(let ((b (allocate-buffer)))
  (parameterize ((*current-buffer* b) (search-invisible 'can-be-opened))
    (with-current-buffer b
      (insert "abcXXXdef")
      (let ((o (make-overlay 4 7)))
        (overlay-put o 'invisible #t)
        (overlay-put o 'isearch-open-invisible (lambda (ov) #f))
        (test-equal "can-be-opened does not open the overlay"
          #f (isearch-range-invisible 4 7))
        (delete-overlay o)))))

(test-end "schemacs_editor_isearch_hidden")
