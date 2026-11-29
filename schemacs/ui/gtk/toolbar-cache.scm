(define-library (schemacs ui gtk toolbar-cache)
  ;; A cache for the Gtk tool bar's buttons, and the reconciliation that
  ;; makes it *incremental* - the tool bar's use of
  ;; `(schemacs ui gtk widget-cache)', the same core the menu bar's cache
  ;; is built on.
  ;;
  ;; **This is a performance departure from GNU Emacs.**
  ;; `update_frame_tool_bar' (`gtkutil.c:5843') walks the item vector
  ;; positionally: for the item at index i it takes the `GtkToolItem'
  ;; built at that position last time and reuses it only if
  ;; `xg_tool_item_stale_p' (`:5712') says the image, the label and the
  ;; box orientation still match. It does not match items that moved,
  ;; and it cannot reuse a button after the bar has shown a different
  ;; item set at all (the isearch tool bar, then the main one again).
  ;; Here every guile-gi call costs milliseconds, so:
  ;;
  ;;  * an item whose identity and appearance are unchanged keeps its
  ;;    widget, wherever it moved;
  ;;  * an enabled flag moving is a `gtk_widget_set_sensitive' on the
  ;;    button that is already there - the loop the C itself runs at
  ;;    `gtkutil.c:6107';
  ;;  * a button that leaves the bar - the whole of one tool bar giving
  ;;    way to another - goes to the shared cache's *pool*, so the
  ;;    configuration that comes back (the main bar after isearch, the
  ;;    isearch bar at the next search) is rebuilt from the widgets it
  ;;    already had instead of from scratch.
  ;;
  ;; What a button *is* has to match across two builds for its widget to
  ;; be reused: its key sequence (what a click sends), its kind
  ;; (separator or button), the image chosen for its current
  ;; enabled/selected state, its label, the box orientation the style
  ;; gives it, and its help string. That is `xg_tool_item_stale_p''s
  ;; comparison widened by the key and the tooltip, because this cache
  ;; may move a button to a new position where a different item would
  ;; otherwise sit - a reused widget that answered a different key would
  ;; be a wrong command, and a different tooltip would be a wrong hint.
  ;;
  ;; The library knows nothing about Gtk: the front end supplies a
  ;; `<toolbar-builder>', exactly as the menu bar's cache does.

  (import
    (scheme base)
    (only (schemacs keyboard)
          tool-bar-item-key tool-bar-item-enabled-p tool-bar-item-selected-p
          tool-bar-item-caption tool-bar-item-images tool-bar-item-type
          tool-bar-item-help tool-bar-item-label tool-bar-item-vert-only
          tool-bar-item-nslots)
    (only (schemacs ui gtk widget-cache)
          make-bar-builder make-bar-cache empty-bar-cache bar-cache-apply
          bar-cache-group-state make-cache-child cache-child-data
          cache-plan))

  (export
   ;; the front end's half
   <toolbar-builder> toolbar-builder? make-toolbar-builder
   toolbar-builder-make-item toolbar-builder-set-enabled
   toolbar-builder-set-children
   ;; what the cache records
   <toolbar-cache-state> toolbar-cache-state?
   toolbar-cache-state-style toolbar-cache-state-items
   toolbar-cache-state-descriptors toolbar-cache-state-children
   <toolbar-child> toolbar-child? toolbar-child-key toolbar-child-widget
   toolbar-child-button toolbar-child-label toolbar-child-enabled
   set!toolbar-child-enabled
   ;; the entry point
   toolbar-cache-apply toolbar-cache-current? toolbar-cache-state
   ;; the per-item rules, for tests and for a front end that wants them
   toolbar-item-descriptor toolbar-item-image-choice toolbar-descriptors)

  (begin

    (define-record-type <toolbar-builder>
      (make-toolbar-builder make-item set-enabled set-children)
      toolbar-builder?
      (make-item    toolbar-builder-make-item)
      (set-enabled  toolbar-builder-set-enabled)
      (set-children toolbar-builder-set-children))
    ;; ^ The front end's procedures.
    ;;
    ;; `MAKE-ITEM DATA' answers `(WIDGET BUTTON LABEL)': the
    ;; `GtkToolItem' (or separator item), the widget a sensitivity is
    ;; set on (#f for a separator), and the label widget (#f when the
    ;; item draws none). DATA is the descriptor's payload:
    ;; `(KEY TYPE CHOSEN-IMAGE LABEL HELP HORIZ TEXT-IMAGE ENABLED)'.
    ;;
    ;; `SET-ENABLED BUTTON VALUE' is `gtk_widget_set_sensitive'.
    ;;
    ;; `SET-CHILDREN BAR WIDGETS' makes the bar show WIDGETS in order.

    (define-record-type <toolbar-child>
      (make-toolbar-child key widget button label enabled)
      toolbar-child?
      (key     toolbar-child-key)
      (widget  toolbar-child-widget)
      (button  toolbar-child-button)
      (label   toolbar-child-label)
      (enabled toolbar-child-enabled set!toolbar-child-enabled))
    ;; ^ `ENABLED' is what the button's sensitivity was last set to, so
    ;; an unchanged flag costs no toolkit call at all.

    (define-record-type <toolbar-cache-state>
      (make-toolbar-cache-state style items descriptors children)
      toolbar-cache-state?
      (style       toolbar-cache-state-style)
      (items       toolbar-cache-state-items)
      (descriptors toolbar-cache-state-descriptors)
      (children    toolbar-cache-state-children))

    ;;--------------------------------------------------------------
    ;; Reading a `tool_bar_items' vector - `update_frame_tool_bar''s
    ;; per-item loop, up to the point where it draws
    ;;--------------------------------------------------------------

    (define (toolbar-item-image-choice images enabled selected)
      ;; The image the button draws, `gtkutil.c:6010''s four-way
      ;; choice: a vector of four is `TOOL_BAR_IMAGE_ENABLED_SELECTED',
      ;; `ENABLED_DESELECTED', `DISABLED_SELECTED', `DISABLED_DESELECTED'
      ;; (`dispextern.h:3500'); anything else is itself.
      ;;--------------------------------------------------------------
      (if (and (vector? images) (>= (vector-length images) 4))
          (vector-ref images (cond ((and enabled selected) 0)
                                   (enabled 1)
                                   (selected 2)
                                   (else 3)))
          images))

    (define (toolbar-item-label items base style)
      ;; `update_frame_tool_bar''s label rule (`gtkutil.c:5994'): none
      ;; for an image-only bar, and none for a `:vert-only' item on a
      ;; horizontal bar; the C passes NULL for a nil label and "" for a
      ;; non-string one (`:6008').
      ;;--------------------------------------------------------------
      (let* ((vert-only (vector-ref items (+ base tool-bar-item-vert-only)))
             (text-image (eq? style 'text-image-horiz))
             (horiz (or (eq? style 'both-horiz) text-image)))
        (and (not (or (eq? style 'image) (and vert-only horiz)))
             (let ((raw (vector-ref items (+ base tool-bar-item-label))))
               (cond ((not raw) #f)
                     ((string? raw) raw)
                     (else ""))))))

    (define (toolbar-item-descriptor items base style)
      ;; One item of the vector as a widget-cache descriptor: its match
      ;; key, whether a pool may answer it, and the payload a builder
      ;; makes the widget from.
      ;;
      ;; A separator's identity is its kind alone: its key slot is nil
      ;; and its drawing is a fixed widget.
      ;;--------------------------------------------------------------
      (let* ((key (vector-ref items (+ base tool-bar-item-key)))
             (type (vector-ref items (+ base tool-bar-item-type)))
             (enabled (vector-ref items (+ base tool-bar-item-enabled-p)))
             (selected (vector-ref items (+ base tool-bar-item-selected-p)))
             (text-image (eq? style 'text-image-horiz))
             (horiz (or (eq? style 'both-horiz) text-image)))
        (if (eq? type #t)
            (let ((payload (list key type #f #f #f horiz text-image enabled)))
              (cons (toolbar-payload-key payload) (cons #f payload)))
            (let* ((label (toolbar-item-label items base style))
                   (help (or (vector-ref items (+ base tool-bar-item-help))
                             (vector-ref items (+ base tool-bar-item-caption))))
                   (images (vector-ref items (+ base tool-bar-item-images)))
                   (chosen (if (eq? style 'text)
                               #f
                               (toolbar-item-image-choice
                                images enabled selected)))
                   (payload (list key type chosen label help horiz
                                  text-image enabled)))
              (cons (toolbar-payload-key payload) (cons #f payload))))))

    (define (toolbar-payload-key data)
      ;; What two payloads must share for the same widget to be reused:
      ;; everything that reaches the widget except the flags that can be
      ;; patched in place.
      ;;--------------------------------------------------------------
      (list (list-ref data 0) (list-ref data 1) (list-ref data 2)
            (list-ref data 3) (list-ref data 5) (list-ref data 6)
            (list-ref data 4)))

    (define (toolbar-descriptors style items)
      ;; Every item of the vector as a descriptor, in order.
      ;;--------------------------------------------------------------
      (let ((n (quotient (vector-length items) tool-bar-item-nslots)))
        (let loop ((i 0) (acc '()))
          (if (>= i n)
              (reverse acc)
              (loop (+ i 1)
                    (cons (toolbar-item-descriptor
                           items (* i tool-bar-item-nslots) style)
                          acc))))))

    ;;--------------------------------------------------------------
    ;; Building the buttons
    ;;--------------------------------------------------------------

    (define (toolbar-materialize! builder plan)
      ;; PLAN's children, reusing the widgets it names and making the
      ;; rest. A reused button still has its sensitivity brought up to
      ;; date, because the flag is not part of its identity.
      ;;--------------------------------------------------------------
      (let loop ((rest plan) (children '()))
        (if (null? rest)
            (reverse children)
            (let ((step (car rest)))
              (if (eq? (car step) 'reuse)
                  (let* ((child (cache-child-data (cadr step)))
                         (data (cddr step))
                         (enabled (list-ref data 7)))
                    (unless (equal? (toolbar-child-enabled child) enabled)
                      (let ((button (toolbar-child-button child)))
                        (when button
                          ((toolbar-builder-set-enabled builder) button
                           enabled)))
                      (set!toolbar-child-enabled child enabled))
                    (loop (cdr rest) (cons child children)))
                  (let* ((data (cdr step))
                         (made ((toolbar-builder-make-item builder) data)))
                    (loop (cdr rest)
                          (cons (make-toolbar-child
                                 (toolbar-payload-key data)
                                 (list-ref made 0)
                                 (list-ref made 1)
                                 (list-ref made 2)
                                 (list-ref data 7))
                                children))))))))

    ;;--------------------------------------------------------------
    ;; The toolbar builder interface, in widget-cache's terms
    ;;--------------------------------------------------------------

    (define (toolbar-bar-builder builder)
      (make-bar-builder
       ;; make-group: the bar's first build, or a configuration (a style)
       ;; it has not shown before. The pool can answer items.
       (lambda (group pool)
         (let* ((style (list-ref group 2))
                (items (list-ref group 3))
                (descriptors (toolbar-descriptors style items)))
           (call-with-values
            (lambda () (cache-plan descriptors pool))
            (lambda (plan pool*)
              (values (make-toolbar-cache-state
                       style items descriptors
                       (toolbar-materialize! builder plan))
                      pool*)))))
       ;; same?: the style and the whole vector are identical.
       (lambda (state group)
         (and (eq? (toolbar-cache-state-style state) (list-ref group 2))
              (equal? (toolbar-cache-state-items state) (list-ref group 3))))
       ;; patch!: only enabled flags moved, and no image changed with
       ;; them. Anything else - a label, an image, the item set - is a
       ;; reconcile.
       (lambda (state group)
         (let* ((style (list-ref group 2))
                (items (list-ref group 3))
                (old (toolbar-cache-state-descriptors state))
                (new (toolbar-descriptors style items)))
           (and (eq? style (toolbar-cache-state-style state))
                (= (length old) (length new))
                (let check ((os old) (ns new))
                  (cond ((null? os) #t)
                        ((equal? (car (car os)) (car (car ns)))
                         (check (cdr os) (cdr ns)))
                        (else #f)))
                (begin
                  (let apply-changes ((os old) (ns new)
                                      (cs (toolbar-cache-state-children state)))
                    (if (null? os)
                        #t
                        (let ((old-enabled (list-ref (cddr (car os)) 7))
                              (new-enabled (list-ref (cddr (car ns)) 7))
                              (child (car cs)))
                          (unless (equal? old-enabled new-enabled)
                            (let ((button (toolbar-child-button child)))
                              (when button
                                ((toolbar-builder-set-enabled builder) button
                                 new-enabled)))
                            (set!toolbar-child-enabled child new-enabled))
                          (apply-changes (cdr os) (cdr ns) (cdr cs)))))))))
       ;; adopt!: take on the new vector and its descriptors; the
       ;; children are the widgets that are already there.
       (lambda (state group)
         (let ((style (list-ref group 2))
               (items (list-ref group 3)))
           (make-toolbar-cache-state style items
                                     (toolbar-descriptors style items)
                                     (toolbar-cache-state-children state))))
       ;; reconcile!: rebuild the item set, reusing every button whose
       ;; identity still matches - the pool too, so a configuration that
       ;; left the bar and came back does no widget work.
       (lambda (state group pool)
         (let* ((style (list-ref group 2))
                (items (list-ref group 3))
                (descriptors (toolbar-descriptors style items))
                (available
                 (append (map (lambda (child)
                                (make-cache-child (toolbar-child-key child)
                                                  child))
                              (toolbar-cache-state-children state))
                         pool)))
           (call-with-values
            (lambda () (cache-plan descriptors available))
            (lambda (plan pool*)
              (values (make-toolbar-cache-state
                       style items descriptors
                       (toolbar-materialize! builder plan))
                      pool*)))))
       ;; release: every button the group was showing.
       (lambda (state)
         (map (lambda (child)
                (make-cache-child (toolbar-child-key child) child))
              (toolbar-cache-state-children state)))
       ;; group-widgets
       (lambda (state)
         (map toolbar-child-widget (toolbar-cache-state-children state)))
       ;; set-bar-children
       (lambda (bar widgets)
         ((toolbar-builder-set-children builder) bar widgets))))

    ;;--------------------------------------------------------------
    ;; The entry point
    ;;--------------------------------------------------------------

    (define (toolbar-cache-apply cache style items bar builder)
      ;; Bring BAR up to date with the tool-bar item vector ITEMS under
      ;; STYLE, and answer the new cache. The bar is one group; its
      ;; identity is the whole item vector, so a different tool bar (the
      ;; isearch one) reconciles item by item and pools what it drops.
      ;;--------------------------------------------------------------
      (bar-cache-apply (or cache empty-bar-cache)
                       bar
                       (list (list 'tool-bar 'tool-bar style items))
                       (toolbar-bar-builder builder)))

    (define (toolbar-cache-state cache)
      ;; The bar's cached state, or #f - what a test or a probe reads the
      ;; children and the descriptors from.
      ;;--------------------------------------------------------------
      (and cache (bar-cache-group-state cache 'tool-bar)))

    (define (toolbar-cache-current? cache style items)
      ;; Whether CACHE was built from this style and these items, so
      ;; nothing needs to be done at all.
      ;;--------------------------------------------------------------
      (and cache
           (let ((state (bar-cache-group-state cache 'tool-bar)))
             (and state
                  (eq? (toolbar-cache-state-style state) style)
                  (equal? (toolbar-cache-state-items state) items)))))

    ))
