;; Tests for `(schemacs ui gtk menubar-cache)' - the per-entry widget
;; cache that replaces GNU Emacs's rebuild-the-whole-bar rule
;; (`xmenu.c:1082') with reuse, patching and per-item reconciliation.
;;
;; **The gate is equivalence**: an incrementally updated bar must render
;; exactly like one built from scratch from the same world. The builder
;; is a fake - records instead of Gtk calls - so a bar is a plain value a
;; test can compare, and every widget's identity is checkable, which is
;; what pins *reuse* rather than merely the final appearance.
;;
;; A world is a list of `(KEY NAME DESC ...)' entries; a DESC is
;; `(LABEL ENABLED SELECTED TYPE DEF)'. That is the shape
;; `digest_single_submenu' and the `menu_items' vector carry.
;;-------------------------------------------------------------
(import
 (scheme base)
 (scheme write)
 (only (guile) setvbuf)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs menu)
       make-widget-value
       set!widget-value-name set!widget-value-contents
       set!widget-value-next set!widget-value-call-data
       set!widget-value-button-type set!widget-value-enabled!
       set!widget-value-selected! widget-value-enabled?
       widget-value-selected? widget-value-name widget-value-contents
       widget-value-next widget-value-call-data
       widget-value-button-type
       menu-items-item-name menu-items-item-enable
       menu-items-item-selected menu-items-item-type
       menu-items-item-definition menu-items-item-length)
 (prefix (only (schemacs ui gtk menubar-cache)
               make-menubar-builder
               menubar-cache-apply menubar-cache-entry
               menubar-entry-state menubar-entry-start menubar-entry-key
               menubar-state-children
               menubar-child-widget menubar-child-boxes
               menubar-child-widgets
               menubar-slice-toggle-only? menubar-toggle-changes)
         mc:))

(setvbuf (current-output-port) 'none)

;;----------------------------------------------------------------------
;; The fake widgets
;;----------------------------------------------------------------------
;; An item is `#(item LABEL ENABLED SELECTED SUBMENU)'; a menu and a bar
;; are `(menu . CHILDREN)' and `(bar . CHILDREN)'. A widget's identity is
;; the record itself, so `eq?' across two updates says "reused".

(define (fake-menu) (cons 'menu '()))
(define (fake-bar) (cons 'bar '()))

(define (make-fake-item label enabled selected submenu)
  (vector 'item label enabled selected submenu))

(define (render-item item)
  (list (vector-ref item 1)
        (vector-ref item 2)
        (vector-ref item 3)
        (let ((menu (vector-ref item 4)))
          (and menu (map render-item (cdr menu))))))

(define (render-bar bar) (map render-item (cdr bar)))

;;----------------------------------------------------------------------
;; The fake builder
;;----------------------------------------------------------------------
;; `MAKE-ITEM' builds the child and, for a `widget_value' with contents,
;; its submenu - the shape `pgtk-create-one-menuitem' has. It answers one
;; box per call-data and the absolute `(INDEX . WIDGET)' list.

(define (build-fake-subtree wv)
  ;; answers (values ITEM BOXES WIDGETS)
  (let-values
      (((children child-boxes child-widgets)
        (let loop ((child (widget-value-contents wv))
                   (items '()) (boxes '()) (widgets '()))
          (if (not child)
              (values (reverse items) boxes widgets)
              (let-values (((item box widget) (build-fake-subtree child)))
                (loop (widget-value-next child)
                      (cons item items)
                      (append box boxes)
                      (append widget widgets)))))))
    (let* ((call-data (widget-value-call-data wv))
           (menu (and (pair? children) (cons 'menu children)))
           (item (make-fake-item (widget-value-name wv)
                                 (widget-value-enabled? wv)
                                 (widget-value-selected? wv)
                                 menu))
           (boxes (if (integer? call-data)
                      (cons (cons call-data #f) child-boxes)
                      child-boxes))
           (widgets (if (integer? call-data)
                        (cons (cons call-data item) child-widgets)
                        child-widgets)))
      (values item boxes widgets))))

(define (fake-builder)
  (mc:make-menubar-builder
   ;; make-top
   (lambda (name wv)
     (make-fake-item name (widget-value-enabled? wv)
                     (widget-value-selected? wv) #f))
   ;; make-item: (WIDGET GROUP BOXES WIDGETS)
   (lambda (wv start group)
     (let-values (((item boxes widgets) (build-fake-subtree wv)))
       (list item group boxes widgets)))
   fake-menu
   ;; set-children
   (lambda (menu widgets) (set-cdr! menu widgets))
   ;; set-submenu
   (lambda (item menu) (vector-set! item 4 menu))
   ;; show-menu
   (lambda (menu) #t)
   ;; set-enabled / set-selected
   (lambda (item value) (vector-set! item 2 value))
   (lambda (item value) (vector-set! item 3 value))
   ;; bar-set-children
   (lambda (bar widgets) (set-cdr! bar widgets))))

;;----------------------------------------------------------------------
;; A world, as specs and a `menu_items' vector
;;----------------------------------------------------------------------

(define (world->specs world)
  ;; answers (values SPECS VECTOR), one spec per bar entry in order
  (let* ((slots (let loop ((rest world) (n 0))
                  (if (null? rest) n
                      (loop (cdr rest)
                            (+ n (* (length (list-ref (car rest) 2))
                                    menu-items-item-length))))))
         (vector (make-vector (max slots 1) #f)))
    (let loop ((rest world) (i 0) (specs '()))
      (if (null? rest)
          (values (reverse specs) vector)
          (let* ((entry (car rest))
                 (key (list-ref entry 0))
                 (name (list-ref entry 1))
                 (descs (list-ref entry 2))
                 (start i))
            (let desc-loop ((ds descs) (idx i) (first #f) (prev #f))
              (if (null? ds)
                  (let ((item (make-widget-value name #f #t #f)))
                    (set!widget-value-name item name)
                    (set!widget-value-enabled! item #t)
                    (set!widget-value-button-type item 'none)
                    (set!widget-value-contents item first)
                    (loop (cdr rest) idx
                          (cons (list key name start item
                                      (vector-copy vector start idx))
                                specs)))
                  (let* ((d (car ds))
                         (label (list-ref d 0))
                         (enable (list-ref d 1))
                         (selected (list-ref d 2))
                         (type (list-ref d 3))
                         (def (list-ref d 4))
                         (child (make-widget-value label #f enable #f)))
                    (vector-set! vector (+ idx menu-items-item-name) label)
                    (vector-set! vector (+ idx menu-items-item-enable) enable)
                    (vector-set! vector (+ idx menu-items-item-selected)
                                 selected)
                    (vector-set! vector (+ idx menu-items-item-type) type)
                    (vector-set! vector (+ idx menu-items-item-definition) def)
                    (set!widget-value-enabled! child enable)
                    (set!widget-value-selected! child selected)
                    (set!widget-value-button-type child (or type 'none))
                    (set!widget-value-call-data child idx)
                    (when prev (set!widget-value-next prev child))
                    (desc-loop (cdr ds) (+ idx menu-items-item-length)
                               (or first child) child)))))))))

(define (apply-world cache bar world)
  (let-values (((specs vector) (world->specs world)))
    (mc:menubar-cache-apply cache bar specs vector (fake-builder))))

(define (fresh-render world)
  (let ((bar (fake-bar)))
    (apply-world '() bar world)
    (render-bar bar)))

(define (bar-item bar key-name)
  (let loop ((items (cdr bar)))
    (cond ((null? items) #f)
          ((string=? (vector-ref (car items) 1) key-name) (car items))
          (else (loop (cdr items))))))

(define (child-item item label)
  (let loop ((items (cdr (vector-ref item 4))))
    (cond ((null? items) #f)
          ((string=? (vector-ref (car items) 1) label) (car items))
          (else (loop (cdr items))))))

(define (child-record cache key label)
  (let* ((entry (mc:menubar-cache-entry cache key))
         (state (mc:menubar-entry-state entry)))
    (let loop ((children (mc:menubar-state-children state)))
      (cond ((null? children) #f)
            ((string=? (vector-ref (mc:menubar-child-widget (car children)) 1)
                       label)
             (car children))
            (else (loop (cdr children)))))))

(define (box-value cache key label)
  (let ((child (child-record cache key label)))
    (and child (car (car (mc:menubar-child-boxes child))))))

;;----------------------------------------------------------------------
;; The tests
;;----------------------------------------------------------------------

(test-begin "schemacs_menubar_cache")

(define world-one
  '((file "File" (("Save" #t #f #f save-buffer)))
    (edit "Edit" (("Undo" #t #f #f undo)
                  ("Redo" #f #f #f redo)))))

(define bar (fake-bar))
(define cache (apply-world '() bar world-one))

(test-equal "a first build renders every entry in order"
  (fresh-render world-one)
  (render-bar bar))

(test-equal "and caches one entry per menu-bar key, in display order"
  '(file edit)
  (map (lambda (e) (mc:menubar-entry-key e)) cache))

(test-equal "the first entry starts at index 0 and the second after it"
  '(0 8) (map (lambda (e) (mc:menubar-entry-start e)) cache))

;; An enable flag changing is patched, not rebuilt: the Undo widget is the
;; same object after the change.
(let ((undo-before (child-item (bar-item bar "Edit") "Undo")))
  (define world-two
    '((file "File" (("Save" #t #f #f save-buffer)))
      (edit "Edit" (("Undo" #t #f #f undo)
                    ("Redo" #t #f #f redo)))))
  (define cache2 (apply-world cache bar world-two))
  (test-equal "an enabled-only change renders like a fresh build"
    (fresh-render world-two) (render-bar bar))
  (test-assert "and the unchanged item's widget was reused"
    (eq? undo-before (child-item (bar-item bar "Edit") "Undo")))
  (test-assert "while the changed flag reached the widget"
    (vector-ref (child-item (bar-item bar "Edit") "Redo") 2))
  (set! cache cache2))

;; Inserting an item before the others moves every later item's
;; `call_data' - the boxes the click callbacks read - without rebuilding
;; the widgets.
(let ((undo-before (child-item (bar-item bar "Edit") "Undo"))
      (redo-before (child-item (bar-item bar "Edit") "Redo")))
  (define world-three
    '((file "File" (("Save" #t #f #f save-buffer)))
      (edit "Edit" (("Copy" #t #f #f kill-ring-save)
                    ("Undo" #t #f #f undo)
                    ("Redo" #t #f #f redo)))))
  (define cache3 (apply-world cache bar world-three))
  (test-equal "an inserted item renders like a fresh build"
    (fresh-render world-three) (render-bar bar))
  (test-assert "the items after it kept their widgets"
    (and (eq? undo-before (child-item (bar-item bar "Edit") "Undo"))
         (eq? redo-before (child-item (bar-item bar "Edit") "Redo"))))
  (test-equal "and their call-data boxes moved with them"
    '(16 24)
    (list (box-value cache3 'edit "Undo")
          (box-value cache3 'edit "Redo")))
  (set! cache cache3))

;; Reordering two items keeps both widgets.
(let ((undo-before (child-item (bar-item bar "Edit") "Undo"))
      (redo-before (child-item (bar-item bar "Edit") "Redo")))
  (define world-four
    '((file "File" (("Save" #t #f #f save-buffer)))
      (edit "Edit" (("Copy" #t #f #f kill-ring-save)
                    ("Redo" #t #f #f redo)
                    ("Undo" #t #f #f undo)))))
  (define cache4 (apply-world cache bar world-four))
  (test-equal "a reordering renders like a fresh build"
    (fresh-render world-four) (render-bar bar))
  (test-assert "both moved items are the same widgets"
    (and (eq? undo-before (child-item (bar-item bar "Edit") "Undo"))
         (eq? redo-before (child-item (bar-item bar "Edit") "Redo"))))
  (test-equal "and their boxes follow the new order"
    '(24 16)
    (list (box-value cache4 'edit "Undo")
          (box-value cache4 'edit "Redo")))
  (set! cache cache4))

;; A new entry before the others shifts their starts, and every box with
;; them.
(let ((save-before (child-item (bar-item bar "File") "Save")))
  (define world-five
    '((buffers "Buffers" (("one" #t #f #f one)))
      (file "File" (("Save" #t #f #f save-buffer)))
      (edit "Edit" (("Copy" #t #f #f kill-ring-save)
                    ("Redo" #t #f #f redo)
                    ("Undo" #t #f #f undo)))))
  (define cache5 (apply-world cache bar world-five))
  (test-equal "a new leading entry renders like a fresh build"
    (fresh-render world-five) (render-bar bar))
  (test-assert "and the later entries kept their widgets"
    (eq? save-before (child-item (bar-item bar "File") "Save")))
  (test-equal "with their boxes shifted by one item"
    8 (box-value cache5 'file "Save"))
  (set! cache cache5))

;; Dropping an entry removes its bar item and keeps the others.
(define world-six
  '((file "File" (("Save" #t #f #f save-buffer)))))
(let ((cache6 (apply-world cache bar world-six)))
  (test-equal "a removed entry renders like a fresh build"
    (fresh-render world-six) (render-bar bar))
  (test-equal "and only the surviving entry is in the bar"
    '("File") (map (lambda (i) (vector-ref i 1)) (cdr bar)))
  (test-equal "with the survivor's boxes back at its own start"
    0 (box-value cache6 'file "Save"))
  (set! cache cache6))

;; A renamed menu is a new bar item, because the label is part of the
;; widget.
(let ((old-item (bar-item bar "File")))
  (define world-seven
    '((visiting "Visiting" (("Save" #t #f #f save-buffer)))))
  (apply-world cache bar world-seven)
  (test-equal "a renamed entry renders like a fresh build"
    (fresh-render world-seven) (render-bar bar))
  (test-assert "as a new widget"
    (not (eq? old-item (bar-item bar "Visiting")))))

;; **A rebuild where the entry's own start moves too.** An earlier menu
;; grew, so this entry begins later - and an item was inserted within it.
;; A reused child's call-data box moves by its absolute shift, while its
;; relative widget map moves by that minus the entry's start shift; using
;; one number for both leaves the map pointing at the wrong item, and a
;; later enable patch would then reach the wrong widget.
(let* ((bar (fake-bar))
       (world-a '((file "File" (("Save" #t #f #f save-buffer)))
                  (edit "Edit" (("Copy" #t #f #f kill-ring-save)
                                ("Undo" #t #f #f undo)
                                ("Redo" #f #f #f redo)))))
       (cache-a (apply-world '() bar world-a)))
  (define world-b
    '((file "File" (("Save" #t #f #f save-buffer)
                    ("Extra" #t #f #f extra-command)))
      (edit "Edit" (("Copy" #t #f #f kill-ring-save)
                    ("New" #t #f #f new-command)
                    ("Undo" #t #f #f undo)
                    ("Redo" #f #f #f redo)))))
  (let ((undo-before (child-item (bar-item bar "Edit") "Undo"))
        (cache-b (apply-world cache-a bar world-b)))
    (test-equal "a start move plus an internal insertion renders like fresh"
      (fresh-render world-b) (render-bar bar))
    (test-assert "the moved items kept their widgets"
      (eq? undo-before (child-item (bar-item bar "Edit") "Undo")))
    (test-equal "their boxes moved by the absolute shift"
      '(32 40)
      (list (box-value cache-b 'edit "Undo")
            (box-value cache-b 'edit "Redo")))
    (test-equal "their relative widget keys moved by that minus the start"
      '(#t #t #f)
      (let ((undo (child-record cache-b 'edit "Undo"))
            (redo (child-record cache-b 'edit "Redo")))
        (list (and (assv 16 (mc:menubar-child-widgets undo)) #t)
              (and (assv 24 (mc:menubar-child-widgets redo)) #t)
              (and (assv 8 (mc:menubar-child-widgets undo)) #t))))
    ;; ... and a following enable-only change patches the right widget.
    (define world-c
      '((file "File" (("Save" #t #f #f save-buffer)
                      ("Extra" #t #f #f extra-command)))
        (edit "Edit" (("Copy" #t #f #f kill-ring-save)
                      ("New" #t #f #f new-command)
                      ("Undo" #f #f #f undo)
                      ("Redo" #f #f #f redo)))))
    (apply-world cache-b bar world-c)
    (test-equal "and a later enable patch reaches the right item"
      '(#f #f)
      (list (vector-ref (child-item (bar-item bar "Edit") "Undo") 2)
            (vector-ref (child-item (bar-item bar "Edit") "Redo") 2)))))

;; A submenu holding radio items is rebuilt whole: the widgets are new,
;; and the result is still a fresh build's.
(let* ((bar (fake-bar))
       (world-a '((edit "Edit" (("A" #t #f radio a)
                               ("B" #f #f radio b)))))
       (cache (apply-world '() bar world-a))
       (world-b '((edit "Edit" (("B" #t #f radio b)
                               ("A" #f #f radio a))))))
  (apply-world cache bar world-b)
  (test-equal "a radio submenu reordered renders like a fresh build"
    (fresh-render world-b) (render-bar bar)))

;;----------------------------------------------------------------------
;; A flag's raw value is not its widget state
;;----------------------------------------------------------------------
;; `parse_menu_item` stores the *evaluated* `:toggle` form in the
;; SELECTED slot (`keyboard.c:9708`) without coercing it, and
;; `digest_single_submenu` turns it into the widget's tick with
;; `(not (not selected))`. Emacs really does put a non-boolean there:
;; "Highlight Active Region" answers `t` on one build and `(only . t)`
;; after a mouse click sets the buffer's transient-mark-mode, and both
;; draw a checked box. A click used to reconcile the whole Options menu
;; for it - 120 Gtk widgets, a second and a half - because the cache
;; compared the raw values and demanded booleans.

(define (one-item-slice enable selected)
  ;; The `menu_items' slice of one bar entry holding one item: a pane
  ;; marker of three slots, then the item's eight.
  (vector #t "" #f "Item" enable #f #f 'def 'toggle selected ""))

(test-equal "a non-boolean flag value that is still true is not a change"
  '(#t ())
  (list (mc:menubar-slice-toggle-only?
         (one-item-slice #t #t) (one-item-slice #t '(only . #t)))
        (mc:menubar-toggle-changes
         (one-item-slice #t #t) (one-item-slice #t '(only . #t)))))

(test-equal "a flag whose truthiness moves is patched, as a boolean"
  '((9 selected . #f) (4 enable . #t))
  (list (car (mc:menubar-toggle-changes
              (one-item-slice #t #t) (one-item-slice #t #f)))
        (car (mc:menubar-toggle-changes
              (one-item-slice #f #t) (one-item-slice '(only . #f) #t)))))

(test-equal "a flag slot moving between false spellings is no change"
  '(#t ())
  (list (mc:menubar-slice-toggle-only?
         (one-item-slice #f #t) (one-item-slice '() #t))
        (mc:menubar-toggle-changes
         (one-item-slice #f #t) (one-item-slice '() #t))))

(test-equal "a non-flag slot moving is still a contents change"
  #f
  (mc:menubar-slice-toggle-only?
   (one-item-slice #t #t) (vector #t "" #f "Other" #t #f #f 'def 'toggle #t "")))

(test-end "schemacs_menubar_cache")
