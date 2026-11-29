;; Tests for `(schemacs ui gtk toolbar-cache)' - the tool bar's use of
;; the shared widget cache.
;;
;; **The gate is equivalence**: an incrementally updated bar must render
;; exactly like one built from scratch from the same item vector, and the
;; widgets it was already showing must be the same objects afterwards.
;; The builder is a fake - records instead of Gtk calls - so a bar is a
;; plain value a test can compare and every widget's identity is
;; checkable, which is what pins *reuse* rather than merely the final
;; appearance.
;;
;; A spec is `(KEY ENABLED SELECTED CAPTION IMAGES TYPE HELP LABEL
;; VERT-ONLY)', the slots of `f->tool_bar_items' this library reads.
;;-------------------------------------------------------------
(import
 (scheme base)
 (scheme write)
 (only (guile) setvbuf)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs keyboard)
       tool-bar-item-key tool-bar-item-enabled-p tool-bar-item-selected-p
       tool-bar-item-caption tool-bar-item-images tool-bar-item-type
       tool-bar-item-help tool-bar-item-label tool-bar-item-vert-only
       tool-bar-item-nslots)
 (prefix (only (schemacs ui gtk toolbar-cache)
               make-toolbar-builder toolbar-cache-apply
               toolbar-cache-current? toolbar-cache-state
               toolbar-cache-state-children
               toolbar-child-key toolbar-child-widget toolbar-child-enabled)
         tc:))

(setvbuf (current-output-port) 'none)

;;----------------------------------------------------------------------
;; The fake widgets
;;----------------------------------------------------------------------
;; A button is `#(tool KEY LABEL ENABLED CHOSEN HELP)'; a separator is
;; `#(sep KEY #f #f #f #f)'. A widget's identity is the vector itself, so
;; `eq?' across two updates says "reused".

(define (fake-bar) (cons 'bar '()))

(define (render-bar bar)
  (map (lambda (w) (vector->list w)) (cdr bar)))

(define (fake-builder)
  (tc:make-toolbar-builder
   ;; make-item: (WIDGET BUTTON LABEL)
   (lambda (data)
     (let ((key (list-ref data 0))
           (type (list-ref data 1))
           (chosen (list-ref data 2))
           (label (list-ref data 3))
           (help (list-ref data 4))
           (enabled (list-ref data 7)))
       (if (eq? type #t)
           (let ((w (vector 'sep key #f #f #f #f)))
             (list w #f #f))
           (let ((w (vector 'tool key label enabled chosen help)))
             (list w w #f)))))
   ;; set-enabled
   (lambda (button value) (vector-set! button 3 value))
   ;; set-children
   (lambda (bar widgets) (set-cdr! bar widgets))))

;;----------------------------------------------------------------------
;; An item vector
;;----------------------------------------------------------------------

(define (make-items specs)
  (let ((v (make-vector (* (length specs) tool-bar-item-nslots) #f)))
    (let loop ((rest specs) (base 0))
      (if (null? rest)
          v
          (let ((spec (car rest)))
            (vector-set! v (+ base tool-bar-item-key) (list-ref spec 0))
            (vector-set! v (+ base tool-bar-item-enabled-p) (list-ref spec 1))
            (vector-set! v (+ base tool-bar-item-selected-p) (list-ref spec 2))
            (vector-set! v (+ base tool-bar-item-caption) (list-ref spec 3))
            (vector-set! v (+ base tool-bar-item-images) (list-ref spec 4))
            (vector-set! v (+ base tool-bar-item-type) (list-ref spec 5))
            (vector-set! v (+ base tool-bar-item-help) (list-ref spec 6))
            (vector-set! v (+ base tool-bar-item-label) (list-ref spec 7))
            (vector-set! v (+ base tool-bar-item-vert-only) (list-ref spec 8))
            (loop (cdr rest) (+ base tool-bar-item-nslots)))))))

(define (apply-items cache items)
  ;; answers (values CACHE BAR)
  (let ((bar (fake-bar)))
    (values (tc:toolbar-cache-apply cache 'both-horiz items bar (fake-builder))
            bar)))

(define (fresh-render items)
  (let ((bar (fake-bar)))
    (tc:toolbar-cache-apply #f 'both-horiz items bar (fake-builder))
    (render-bar bar)))

(define (fresh-render-style style items)
  (let ((bar (fake-bar)))
    (tc:toolbar-cache-apply #f style items bar (fake-builder))
    (render-bar bar)))

(define (widget-for bar key)
  (let loop ((ws (cdr bar)))
    (cond ((null? ws) #f)
          ((eq? (vector-ref (car ws) 1) key) (car ws))
          (else (loop (cdr ws))))))

;;----------------------------------------------------------------------
;; The tests
;;----------------------------------------------------------------------

(test-begin "schemacs_toolbar_cache")

(define main-items
  (make-items
   '((new-file #t #f "New file" "new" #f "Open a new file" "New File" #f)
     (open-file #t #f "Open file" "open" #f "Open a file" "Open File" #f)
     (save-buffer #f #f "Save" "save" #f "Save the buffer" "Save" #f))))

(define bar (fake-bar))
(define cache (tc:toolbar-cache-apply #f 'both-horiz main-items bar
                                      (fake-builder)))

;; Set by the separator test and used by the ones after it.
(define with-sep #f)

(test-equal "a first build draws every item in order"
  (fresh-render main-items)
  (render-bar bar))

(test-equal "and caches one child per item"
  '(new-file open-file save-buffer)
  (map (lambda (child) (car (tc:toolbar-child-key child)))
       (tc:toolbar-cache-state-children (tc:toolbar-cache-state cache))))

(test-assert "the cache recognises its own vector as current"
  (tc:toolbar-cache-current? cache 'both-horiz main-items))

;; An enabled flag changing is patched, not rebuilt.
(let ((open-before (widget-for bar 'open-file))
      (save-before (widget-for bar 'save-buffer)))
  (define main-items-two
    (make-items
     '((new-file #t #f "New file" "new" #f "Open a new file" "New File" #f)
       (open-file #t #f "Open file" "open" #f "Open a file" "Open File" #f)
       (save-buffer #t #f "Save" "save" #f "Save the buffer" "Save" #f))))
  (define cache-two
    (tc:toolbar-cache-apply cache 'both-horiz main-items-two bar
                            (fake-builder)))
  (test-equal "an enabled-only change renders like a fresh build"
    (fresh-render main-items-two) (render-bar bar))
  (test-assert "and neither button was rebuilt"
    (and (eq? open-before (widget-for bar 'open-file))
         (eq? save-before (widget-for bar 'save-buffer))))
  (test-assert "while the flag reached the button"
    (vector-ref (widget-for bar 'save-buffer) 3))
  (set! cache cache-two))

;; A label change rebuilds that button and no other.
(let ((open-before (widget-for bar 'open-file))
      (save-before (widget-for bar 'save-buffer)))
  (define main-items-three
    (make-items
     '((new-file #t #f "New file" "new" #f "Open a new file" "New File" #f)
       (open-file #t #f "Open file" "open" #f "Open a file" "Open File" #f)
       (save-buffer #t #f "Save" "save" #f "Save the buffer" "Save As" #f))))
  (define cache-three
    (tc:toolbar-cache-apply cache 'both-horiz main-items-three bar
                            (fake-builder)))
  (test-equal "a label change renders like a fresh build"
    (fresh-render main-items-three) (render-bar bar))
  (test-assert "the renamed button is a new widget"
    (not (eq? save-before (widget-for bar 'save-buffer))))
  (test-assert "and the others kept theirs"
    (eq? open-before (widget-for bar 'open-file)))
  (set! cache cache-three))

;; Inserting an item before the others keeps every later widget.
(let ((open-before (widget-for bar 'open-file))
      (save-before (widget-for bar 'save-buffer)))
  (define main-items-four
    (make-items
     '((new-file #t #f "New file" "new" #f "Open a new file" "New File" #f)
       (undo #t #f "Undo" "undo" #f "Undo the change" "Undo" #f)
       (open-file #t #f "Open file" "open" #f "Open a file" "Open File" #f)
       (save-buffer #t #f "Save" "save" #f "Save the buffer" "Save As" #f))))
  (define cache-four
    (tc:toolbar-cache-apply cache 'both-horiz main-items-four bar
                            (fake-builder)))
  (test-equal "an inserted item renders like a fresh build"
    (fresh-render main-items-four) (render-bar bar))
  (test-assert "and the items after it kept their widgets"
    (and (eq? open-before (widget-for bar 'open-file))
         (eq? save-before (widget-for bar 'save-buffer))))
  (set! cache cache-four))

;; Reordering keeps every widget.
(let ((undo-before (widget-for bar 'undo))
      (open-before (widget-for bar 'open-file)))
  (define main-items-five
    (make-items
     '((open-file #t #f "Open file" "open" #f "Open a file" "Open File" #f)
       (new-file #t #f "New file" "new" #f "Open a new file" "New File" #f)
       (undo #t #f "Undo" "undo" #f "Undo the change" "Undo" #f)
       (save-buffer #t #f "Save" "save" #f "Save the buffer" "Save As" #f))))
  (define cache-five
    (tc:toolbar-cache-apply cache 'both-horiz main-items-five bar
                            (fake-builder)))
  (test-equal "a reordering renders like a fresh build"
    (fresh-render main-items-five) (render-bar bar))
  (test-assert "and both moved items are the same widgets"
    (and (eq? undo-before (widget-for bar 'undo))
         (eq? open-before (widget-for bar 'open-file))))
  (set! cache cache-five))

;; A separator is a widget of its own kind, and it is matched by kind.
(let ((new-before (widget-for bar 'new-file)))
  (set! with-sep
    (make-items
     '((open-file #t #f "Open file" "open" #f "Open a file" "Open File" #f)
       (new-file #t #f "New file" "new" #f "Open a new file" "New File" #f)
       (nil #f #f #f #f #t #f #f #f)
       (undo #t #f "Undo" "undo" #f "Undo the change" "Undo" #f)
       (save-buffer #t #f "Save" "save" #f "Save the buffer" "Save As" #f))))
  (define cache-sep
    (tc:toolbar-cache-apply cache 'both-horiz with-sep bar (fake-builder)))
  (test-equal "a separator renders in place"
    (fresh-render with-sep) (render-bar bar))
  (test-assert "and did not disturb its neighbours"
    (eq? new-before (widget-for bar 'new-file)))
  (set! cache cache-sep))

;; **The point of the pool.** A different tool bar (isearch) replaces the
;; whole item set; the main bar's buttons are remembered, so going back
;; to it reuses them all.
(let ((new-before (widget-for bar 'open-file))
      (save-before (widget-for bar 'save-buffer)))
  (define isearch-items
    (make-items
     '((isearch-repeat-forward #t #f "Repeat" "fwd" #f "Repeat forward" #f #f)
       (isearch-abort #t #f "Abort" "abort" #f "Abort" #f #f)
       (isearch-done #t #f "Finish" "done" #f "Finish" #f #f))))
  (define cache-isearch
    (tc:toolbar-cache-apply cache 'both-horiz isearch-items bar
                            (fake-builder)))
  (test-equal "another tool bar renders like a fresh build"
    (fresh-render isearch-items) (render-bar bar))
  (test-assert "and none of its buttons was one of the main bar's"
    (not (eq? new-before (widget-for bar 'open-file))))
  (define cache-main
    (tc:toolbar-cache-apply cache-isearch 'both-horiz with-sep bar
                            (fake-builder)))
  (test-equal "coming back renders like a fresh build"
    (fresh-render with-sep) (render-bar bar))
  (test-assert "and every main-bar button was reused from the pool"
    (and (eq? new-before (widget-for bar 'open-file))
         (eq? save-before (widget-for bar 'save-buffer))))
  (test-assert "with the separator and the rest in order"
    (eq? (car (cdr (cdr (cdr bar)))) (widget-for bar 'nil)))
  (set! cache cache-main))

;; The style is part of what a button *is*: an image-only bar drops the
;; labels, so every label-carrying widget is rebuilt.
(let ((open-before (widget-for bar 'open-file)))
  (define cache-image
    (tc:toolbar-cache-apply cache 'image with-sep bar (fake-builder)))
  (test-equal "a style change renders like a fresh build"
    (fresh-render-style 'image with-sep) (render-bar bar))
  (test-assert "and rebuilt the labelled buttons"
    (not (eq? open-before (widget-for bar 'open-file))))
  (test-assert "an image-only bar has no labels"
    (let loop ((ws (cdr bar)))
      (or (null? ws)
          (and (eq? (vector-ref (car ws) 2) #f)
               (loop (cdr ws))))))
  (set! cache cache-image))

;; A vector of four images chooses by enabled/selected, and an enabled
;; change that swaps the image must rebuild that button - the C's stale
;; check sees the new stock name (`gtkutil.c:5712').
(let* ((images (vector "on" "enabled" "selected" "off")))
  (define chooser-on
    (make-items
     '((open-file #t #f "Open file" #f #f "Open a file" "Open File" #f))))
  (define chooser-off
    (make-items
     '((open-file #f #f "Open file" #f #f "Open a file" "Open File" #f))))
  ;; Put the four-image vector into both.
  (let ((set-img (lambda (v) (vector-set! v tool-bar-item-images images))))
    (set-img chooser-on) (set-img chooser-off))
  (define c1 (tc:toolbar-cache-apply #f 'both-horiz chooser-on bar
                                     (fake-builder)))
  (test-equal "the enabled image is chosen when enabled"
    "enabled" (vector-ref (widget-for bar 'open-file) 4))
  (let ((img-before (widget-for bar 'open-file)))
    (define c2 (tc:toolbar-cache-apply c1 'both-horiz chooser-off bar
                                       (fake-builder)))
    (test-equal "the disabled image replaces it"
      "off" (vector-ref (widget-for bar 'open-file) 4))
    (test-assert "and the button was rebuilt to draw it"
      (not (eq? img-before (widget-for bar 'open-file))))
    (set! cache c2)))

(test-end "schemacs_toolbar_cache")
