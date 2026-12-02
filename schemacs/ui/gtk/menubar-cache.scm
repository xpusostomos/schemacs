(define-library (schemacs ui gtk menubar-cache)
  ;; A cache for the Gtk menu bar's widgets, and the reconciliation that
  ;; makes it *incremental*.
  ;;
  ;; **This is a performance departure from GNU Emacs, and it lives in its
  ;; own library so that the Emacs-shaped builders in `pgtk.scm' stay
  ;; Emacs-shaped.** `set_frame_menubar` compares the built `menu_items`
  ;; vector and, when it differs, recreates the whole widget tree
  ;; (`xmenu.c:1082`); in C that is cheap. Here every GObject call crosses
  ;; guile-gi at a few milliseconds, so one changed flag rebuilt the whole
  ;; bar - measured at **1842 ms per `C-x o`**, because `select-window`
  ;; records the buffer and the Buffers menu's two most recent entries
  ;; swap (a real change, Emacs's rule too).
  ;;
  ;; The cache is per bar entry (one per menu-bar key):
  ;;
  ;;  * the built `menu_items` slice identical - the widgets are current;
  ;;  * only boolean enabled/selected slots moved - patch those widgets;
  ;;  * the contents changed - reconcile item by item, so the widgets of
  ;;    the items that did not change, and the top-level `GtkMenuItem`
  ;;    itself, are reused.
  ;;
  ;; **Reuse is sound only because an item's `call_data` is a box, not a
  ;; number.** The `menu_items` index a click resolves through moves when
  ;; an earlier item is inserted; each reused item's boxes are shifted by
  ;; the difference between its old and new call-data, and its widget map
  ;; with them. Emacs has no such problem because it rebuilds every widget
  ;; with the new indexes.
  ;;
  ;; The library is front-end-neutral: all widget work goes through a
  ;; `<menubar-builder>` of procedures, filled by `pgtk.scm` with Gtk calls
  ;; and by the tests with records. That is what lets the test compare an
  ;; incrementally updated bar with one built from scratch.
  ;;
  ;; Named departures, all consequences of reusing widgets:
  ;;
  ;;  * a menu item whose definition is a *fresh* closure on every rebuild
  ;;    cannot be recognised as the same item and is rebuilt (the Buffers
  ;;    menu's per-buffer commands are cached by `menu-bar-update-buffers'
  ;;    for exactly this reason);
  ;;  * a separator's only identity is its kind, so separators are matched
  ;;    position-independently;
  ;;  * a submenu containing radio items is rebuilt whole, because a new
  ;;    radio must join the group of the radio before it and a reused
  ;;    widget's group is Gtk's to answer.
  ;;
  ;; Nothing here exists in GNU Emacs: `set_frame_menubar` has no
  ;; per-entry cache, no boxed call-data and no item reconciliation.

  (import
    (scheme base)
    (only (schemacs menu)
          widget-value? widget-value-name widget-value-contents
          widget-value-next widget-value-call-data
          widget-value-button-type widget-value-enabled?
          widget-value-selected?
          menu-items-item-enable menu-items-item-definition
          menu-items-item-selected menu-items-pane-length
          menu-items-item-length
          ;; The C's `!NILP` for a raw enable/selected slot.
          %menu-flag-set?)
    (only (schemacs keyboard) menu-separator-name?)
    ;; The bar-level cache and the child planner this library and the tool
    ;; bar's cache both stand on (`widget-cache.scm').
    (only (schemacs ui gtk widget-cache)
          make-bar-builder make-bar-cache make-bar-group bar-cache-apply
          bar-cache-groups bar-group-state make-cache-child cache-child-data
          cache-plan))

  (export
   ;; the builder interface - the front end's half
   <menubar-builder> menubar-builder? make-menubar-builder
   menubar-builder-make-top menubar-builder-make-item
   menubar-builder-make-menu menubar-builder-set-children
   menubar-builder-set-submenu menubar-builder-show-menu
   menubar-builder-set-enabled menubar-builder-set-selected
   menubar-builder-bar-set-children
   ;; the cache
   menubar-cache-apply menubar-cache-entry
   menubar-entry? menubar-entry-key menubar-entry-name
   menubar-entry-start menubar-entry-item menubar-entry-slice
   menubar-entry-state
   ;; the classification, for tests and for a front end that wants it
   menubar-slice-flag-slots menubar-slice-toggle-only?
   menubar-toggle-changes menubar-item-identity
   menubar-subtree-anchor menubar-submenu-plan
   ;; what the front end records
   <menubar-state> make-menubar-state menubar-state?
   menubar-state-top menubar-state-menu menubar-state-children
   <menubar-child> make-menubar-child menubar-child?
   menubar-child-identity menubar-child-wv menubar-child-anchor
   set!menubar-child-anchor!
   menubar-child-widget menubar-child-boxes menubar-child-widgets
   menubar-state-widget-at)

  (begin

    ;;--------------------------------------------------------------
    ;; The records
    ;;--------------------------------------------------------------

    (define-record-type <menubar-builder>
      (make-menubar-builder make-top make-item make-menu set-children
                            set-submenu show-menu set-enabled set-selected
                            bar-set-children)
      menubar-builder?
      (make-top       menubar-builder-make-top)
      (make-item      menubar-builder-make-item)
      (make-menu      menubar-builder-make-menu)
      (set-children   menubar-builder-set-children)
      (set-submenu    menubar-builder-set-submenu)
      (show-menu      menubar-builder-show-menu)
      (set-enabled    menubar-builder-set-enabled)
      (set-selected   menubar-builder-set-selected)
      (bar-set-children menubar-builder-bar-set-children))
    ;; ^ The front end's procedures.
    ;;
    ;; `MAKE-TOP NAME ITEM-WV' answers the bar item's `GtkMenuItem' (no
    ;; submenu yet). `MAKE-ITEM WV START GROUP' answers
    ;; `(WIDGET GROUP BOXES WIDGETS)': the child's widget, the radio group
    ;; a following radio must join (`#f' for an item that is not one), the
    ;; call-data boxes created inside it, and `(ABSOLUTE-INDEX . WIDGET)'
    ;; for every item in its subtree. `SET-CHILDREN MENU WIDGETS' replaces
    ;; MENU's children (the menu shell is reused, so this is also where
    ;; the widgets being kept leave the old order).

    (define-record-type <menubar-child>
      (make-menubar-child identity wv anchor widget boxes widgets)
      menubar-child?
      (identity menubar-child-identity)
      (wv       menubar-child-wv)
      ;; the item's first absolute call-data index in this subtree - what
      ;; says how far its boxes move when an item is inserted before it
      (anchor   menubar-child-anchor set!menubar-child-anchor!)
      (widget   menubar-child-widget)
      (boxes    menubar-child-boxes)     ; absolute call-data boxes
      (widgets  menubar-child-widgets))  ; (RELATIVE-INDEX . WIDGET)

    (define-record-type <menubar-state>
      (make-menubar-state top menu children)
      menubar-state?
      (top      menubar-state-top)
      (menu     menubar-state-menu)
      (children menubar-state-children))

    (define-record-type <menubar-entry>
      (make-menubar-entry key name start item slice state)
      menubar-entry?
      (key   menubar-entry-key)
      (name  menubar-entry-name  set!menubar-entry-name)
      (start menubar-entry-start set!menubar-entry-start)
      (item  menubar-entry-item  set!menubar-entry-item)
      (slice menubar-entry-slice set!menubar-entry-slice)
      (state menubar-entry-state set!menubar-entry-state))

    (define (menubar-cache-entry cache key)
      ;; The entry for KEY, or #f. A cache is the list of entries in
      ;; display order.
      ;;--------------------------------------------------------------
      (let loop ((rest cache))
        (cond ((null? rest) #f)
              ((equal? (menubar-entry-key (car rest)) key) (car rest))
              (else (loop (cdr rest))))))

    ;;--------------------------------------------------------------
    ;; Reading a `menu_items' slice - menu.c's marker walk
    ;;--------------------------------------------------------------
    ;;
    ;; A slice is one bar entry's range of the built `menu_items' vector.
    ;; The encoding is `menu.c''s: `#f' opens a submenu, `lambda' closes
    ;; it, `#t' is a pane, `quote' is a left/right boundary, and everything
    ;; else is an item of `MENU_ITEMS_ITEM_LENGTH' slots.

    (define (menubar-slice-flag-slots slice)
      ;; The relative indexes in SLICE that are an item's `enabled' or
      ;; `selected' slot, as `(INDEX . KIND)' - the two slots that may
      ;; change without the widgets needing to be rebuilt.
      ;;--------------------------------------------------------------
      (let loop ((i 0) (depth 0) (acc '()))
        (if (>= i (vector-length slice))
            (reverse acc)
            (let ((slot (vector-ref slice i)))
              (cond
               ((eq? slot #f)               ; a submenu opens
                (loop (+ i 1) (+ depth 1) acc))
               ((eq? slot 'lambda)          ; ... and closes
                (loop (+ i 1) (- depth 1) acc))
               ((and (eq? slot #t) (> depth 0))
                ;; A pane's items: the marker is followed by the pane's
                ;; name, prefix and length.
                (loop (+ i menu-items-pane-length) depth acc))
               ((eq? slot 'quote)
                (loop (+ i 1) depth acc))
               ((eq? slot #t)               ; a top-level pane
                (loop (+ i menu-items-pane-length) depth acc))
               (else                        ; an item
                (loop (+ i menu-items-item-length) depth
                      (cons (cons (+ i menu-items-item-enable) 'enable)
                            (cons (cons (+ i menu-items-item-selected)
                                        'selected)
                                  acc)))))))))

    ;; **The raw value is not the widget's state.** `parse_menu_item`
    ;; stores the *evaluated* `:toggle` form in the SELECTED slot
    ;; (`keyboard.c:9708`) without coercing it, so "Highlight Active
    ;; Region" holds `t` on one build and a `(only . t)` on the next -
    ;; both non-nil, the same tick on screen. Comparing the raw values
    ;; made that a contents change, and the Options menu was reconciled
    ;; for it - which always rebuilds its submenu children, 120 Gtk
    ;; widgets and a second and a half per click that moved the mark.
    ;; Compare what the widget draws (`%menu-flag-set?`, the C's
    ;; `!NILP`), not what the slot happens to hold.
    (define (menubar-slice-toggle-only? old new)
      ;; Whether OLD and NEW differ only in enabled/selected slots - the
      ;; change `gtk_widget_set_sensitive' and
      ;; `gtk_check_menu_item_set_active' can apply in place.
      ;;
      ;; **Any difference in those slots qualifies**, whatever the raw
      ;; values are: the widget's state is `%menu-flag-set?` of them, and the
      ;; patch below applies exactly that. Requiring both values to be
      ;; booleans was the bug above - a toggle whose form answers a
      ;; non-boolean non-nil (a cons, a number, a string) is ordinary
      ;; Emacs, and its tick is `!NILP` no matter the type.
      ;;--------------------------------------------------------------
      (and (= (vector-length old) (vector-length new))
           (let ((allowed (menubar-slice-flag-slots new)))
             (let loop ((i 0))
               (cond
                ((>= i (vector-length new)) #t)
                ((equal? (vector-ref old i) (vector-ref new i))
                 (loop (+ i 1)))
                ((assv i allowed)
                 (loop (+ i 1)))
                (else #f))))))

    (define (menubar-toggle-changes old new)
      ;; The flag slots whose *widget state* moved, as
      ;; `(RELATIVE-INDEX KIND . BOOLEAN)', KIND being `enable' or
      ;; `selected' and BOOLEAN what the widget should be set to.
      ;;--------------------------------------------------------------
      (let loop ((slots (menubar-slice-flag-slots new)) (acc '()))
        (if (null? slots)
            (reverse acc)
            (let* ((i (car (car slots)))
                   (kind (cdr (car slots)))
                   (before (%menu-flag-set? (vector-ref old i)))
                   (after (%menu-flag-set? (vector-ref new i))))
              (if (eq? before after)
                  (loop (cdr slots) acc)
                  (loop (cdr slots)
                        (cons (cons i (cons kind after)) acc)))))))

    ;;--------------------------------------------------------------
    ;; Item identity, and the reconciliation plan
    ;;--------------------------------------------------------------

    (define (menubar-item-def wv vector)
      ;; The definition an item stands for - `menu_items' slot
      ;; `MENU_ITEMS_ITEM_DEFINITION' at its `call_data' index - or #f.
      ;;--------------------------------------------------------------
      (let ((i (widget-value-call-data wv)))
        (and (integer? i)
             (< (+ i menu-items-item-definition) (vector-length vector))
             (vector-ref vector (+ i menu-items-item-definition)))))

    (define (menubar-item-identity wv vector)
      ;; What an item *is*, across two builds. A separator is its own
      ;; kind; a submenu is its name; a command is its definition object
      ;; (the Buffers menu's per-buffer commands are stable, so a buffer's
      ;; entry is the same item when it moves); anything else falls back
      ;; to its name.
      ;;--------------------------------------------------------------
      (let ((name (widget-value-name wv)))
        (cond
         ((and (string? name) (menu-separator-name? name)) '(separator))
         ((widget-value-contents wv) (list 'submenu name))
         (else
          (let ((def (menubar-item-def wv vector)))
            (if def
                (list 'command def)
                (list 'name name)))))))

    (define (menubar-subtree-anchor wv)
      ;; The first absolute call-data index under WV - its own if it is an
      ;; item, else the first in its contents - or #f. Two builds of the
      ;; same unchanged subtree differ by exactly `new - old', which is
      ;; how far its boxes must move.
      ;;--------------------------------------------------------------
      (or (let ((i (widget-value-call-data wv)))
            (and (integer? i) i))
          (let loop ((child (widget-value-contents wv)))
            (and child
                 (or (menubar-subtree-anchor child)
                     (loop (widget-value-next child)))))))

    (define (menubar-children wv)
      ;; The bar item's immediate menu children, in display order - the
      ;; `widget_value.contents' list.
      ;;--------------------------------------------------------------
      (let loop ((child (widget-value-contents wv)) (acc '()))
        (if child
            (loop (widget-value-next child) (cons child acc))
            (reverse acc))))

    (define (menubar-any-radio? children)
      (cond ((null? children) #f)
            ((eq? (widget-value-button-type (car children)) 'radio) #t)
            (else (menubar-any-radio? (cdr children)))))

    (define (menubar-submenu-plan item old-state vector)
      ;; The ordered build instructions for ITEM's children:
      ;; `(create WV IDENTITY)' for a child that must be made, and
      ;; `(reuse CHILD NEW-WV)' for one whose widget - and subtree - is
      ;; already there. NEW-WV is the child's `widget_value' in this
      ;; build; its call-data is what the reused subtree's boxes move by.
      ;;
      ;; The matching itself is `(schemacs ui gtk widget-cache)'s
      ;; `cache-plan' - the same planner the tool bar's cache uses. An
      ;; old child becomes a cache child keyed by its identity, so two
      ;; builds of the same item find each other whatever moved; a child
      ;; that is not reused is simply dropped (the menu bar does not pool
      ;; children, so the planner's pool is its old children alone).
      ;;
      ;; A submenu with radio items is rebuilt whole: a newly created
      ;; radio must join the group of the radio before it, and a reused
      ;; widget's group is Gtk's to answer, not this library's.
      ;;
      ;; **A child with contents is always rebuilt.** Its identity would
      ;; be only its name, and its own items are part of this entry's
      ;; slice - so a changed nested menu would otherwise be hidden
      ;; behind a reused widget. The cost is one subtree, and nested
      ;; menus are static.
      ;;--------------------------------------------------------------
      (let ((children (menubar-children item))
            (old (if old-state (menubar-state-children old-state) '())))
        (if (menubar-any-radio? children)
            (map (lambda (wv)
                   (list 'create wv (menubar-item-identity wv vector)))
                 children)
            (call-with-values
             (lambda ()
               (cache-plan
                (map (lambda (wv)
                       (let ((identity (menubar-item-identity wv vector)))
                         (list identity
                               (and (widget-value-contents wv) #t)
                               wv identity)))
                     children)
                (map (lambda (child)
                       (make-cache-child (menubar-child-identity child)
                                         child))
                     old)))
             (lambda (plan leftover)
               ;; LEFTOVER is old widgets nothing this build wanted; they
               ;; are dropped as the menu is refilled.
               (map (lambda (step)
                      (if (eq? (car step) 'reuse)
                          (list 'reuse (cache-child-data (cadr step))
                                (car (cddr step)))
                          (list 'create (cadr step) (car (cddr step)))))
                    plan))))))

    ;;--------------------------------------------------------------
    ;; Applying a plan through the builder
    ;;--------------------------------------------------------------

    (define (menubar-state-widget-at state relative-index)
      ;; The widget whose item is at RELATIVE-INDEX in STATE's submenu,
      ;; or #f.
      ;;--------------------------------------------------------------
      (let loop ((children (menubar-state-children state)))
        (cond ((null? children) #f)
              (else
               (let ((cell (assv relative-index
                                 (menubar-child-widgets (car children)))))
                 (or (and cell (cdr cell))
                     (loop (cdr children))))))))

    (define (menubar-child-shifted child new-wv new-anchor box-shift key-shift)
      ;; CHILD as it is in this build: same widget, boxes moved by
      ;; BOX-SHIFT (they hold `menu_items' indexes, absolute) and the
      ;; widget map moved by KEY-SHIFT (it holds indexes relative to the
      ;; entry's start). The two differ when the entry's own start moved
      ;; as well as the items within it. The new anchor is absolute.
      ;;--------------------------------------------------------------
      (for-each (lambda (box) (set-car! box (+ (car box) box-shift)))
                (menubar-child-boxes child))
      (make-menubar-child
       (menubar-child-identity child)
       new-wv
       (or new-anchor (menubar-child-anchor child))
       (menubar-child-widget child)
       (menubar-child-boxes child)
       (map (lambda (cell) (cons (+ (car cell) key-shift) (cdr cell)))
            (menubar-child-widgets child))))

    (define (menubar-materialize! entry plan start old-start builder)
      ;; Build PLAN's children into the entry's menu, reusing the
      ;; widgets of the old one where the plan says so, and answer the
      ;; new state. OLD-START is where the entry's `menu_items' range
      ;; began before this build: a reused child's relative widget map
      ;; must move by its absolute shift *minus* the entry's own move.
      ;;--------------------------------------------------------------
      (let* ((state (menubar-entry-state entry))
             (top (menubar-state-top state))
             (old-menu (menubar-state-menu state)))
        (if (and (null? plan) (not old-menu))
            ;; No contents and there were none: a bar item that is a
            ;; button.
            (make-menubar-state top #f '())
            ;; **The menu itself is reused too.** Building a fresh one and
            ;; setting it as the item's submenu destroys the old menu - and
            ;; Gtk's destruction of a menu that still held children is what
            ;; printed a `gtk_menu_shell_insert' CRITICAL for each of them
            ;; (the children we did not keep are its to dispose). Reusing
            ;; the shell and replacing its children avoids the destruction
            ;; entirely, and is one fewer `set_submenu' crossing.
            (let* ((fresh? (not old-menu))
                   (menu (if fresh?
                             ((menubar-builder-make-menu builder))
                             old-menu)))
              (let loop ((rest plan) (group #f) (widgets '()) (children '()))
                (if (null? rest)
                    (begin
                      ((menubar-builder-set-children builder) menu
                       (reverse widgets))
                      (when fresh?
                        ((menubar-builder-set-submenu builder) top menu))
                      ((menubar-builder-show-menu builder) menu)
                      (make-menubar-state top menu (reverse children)))
                    (let ((step (car rest)))
                      (if (eq? (car step) 'reuse)
                          (let* ((child (cadr step))
                                 (new-wv (car (cddr step)))
                                 (old-anchor (menubar-child-anchor child))
                                 (new-anchor (menubar-subtree-anchor new-wv))
                                 (box-shift (if (and old-anchor new-anchor)
                                                (- new-anchor old-anchor)
                                                0))
                                 (key-shift (- box-shift (- start old-start)))
                                 (child* (menubar-child-shifted
                                          child new-wv new-anchor
                                          box-shift key-shift))
                                 (widget (menubar-child-widget child*)))
                            ;; It is already in the menu being reused;
                            ;; `set-children` takes every child out and
                            ;; puts the plan's back in order.
                            (loop (cdr rest) group
                                  (cons widget widgets)
                                  (cons child* children)))
                          (let* ((wv (cadr step))
                                 (identity (car (cddr step)))
                                 (made ((menubar-builder-make-item builder)
                                        wv start group))
                                 (widget (list-ref made 0))
                                 (new-group (list-ref made 1))
                                 (boxes (list-ref made 2))
                                 (absolute (list-ref made 3))
                                 (relative (map (lambda (cell)
                                                  (cons (- (car cell) start)
                                                        (cdr cell)))
                                                absolute)))
                            (loop (cdr rest) new-group
                                  (cons widget widgets)
                                  (cons (make-menubar-child
                                         identity wv
                                         (menubar-subtree-anchor wv)
                                         widget boxes relative)
                                        children)))))))))))

    (define (menubar-build-fresh! entry vector builder)
      ;; The first build of an entry: the bar item's shell, then its
      ;; children from an empty plan.
      ;;--------------------------------------------------------------
      (let* ((item (menubar-entry-item entry))
             (top ((menubar-builder-make-top builder)
                   (menubar-entry-name entry) item))
             (empty (make-menubar-state top #f '())))
        (set!menubar-entry-state entry empty)
        (let ((plan (menubar-submenu-plan item empty vector)))
          (set!menubar-entry-state
           entry
           (menubar-materialize! entry plan (menubar-entry-start entry)
                                 (menubar-entry-start entry) builder)))))

    (define (menubar-entry-adopt! entry name start item slice rebase?)
      ;; Take on a new build's identity. When REBASE? - the entry's slice
      ;; did not change internally - every call-data box moves by the
      ;; entry's start delta, and the relative widget maps do not move.
      ;; A rebuilt entry rebases each *reused child* by its own shift
      ;; instead (`menubar-materialize!'), because items within it moved.
      ;;--------------------------------------------------------------
      (let ((delta (- start (menubar-entry-start entry))))
        (set!menubar-entry-name entry name)
        (set!menubar-entry-start entry start)
        (set!menubar-entry-item entry item)
        (set!menubar-entry-slice entry slice)
        (when (and rebase? (not (= delta 0)) (menubar-entry-state entry))
          (for-each
           (lambda (child)
             (for-each (lambda (box)
                         (set-car! box (+ (car box) delta)))
                       (menubar-child-boxes child))
             ;; The anchor is an absolute call-data index too, and a
             ;; later rebuild compares it against the new tree's.
             (let ((anchor (menubar-child-anchor child)))
               (when anchor
                 (set!menubar-child-anchor! child (+ anchor delta)))))
           (menubar-state-children (menubar-entry-state entry))))))

    (define (menubar-apply-toggle-changes! entry changes builder)
      ;; The enabled/selected-only change, applied to the widgets that are
      ;; already there.
      ;;--------------------------------------------------------------
      (let ((state (menubar-entry-state entry)))
        (when state
          (for-each
           (lambda (change)
             (let* ((slot (car change))
                    (kind (cadr change))
                    (value (cddr change))
                    ;; The widget map is keyed by an item's `call_data',
                    ;; which is its NAME slot (`MENU_ITEMS_ITEM_NAME');
                    ;; the change is the ENABLE or SELECTED slot, so the
                    ;; item's base is the slot minus that offset
                    ;; (`xmenu.c:1082' does the same arithmetic on
                    ;; `menu_items').
                    (relative (if (eq? kind 'enable)
                                  (- slot menu-items-item-enable)
                                  (- slot menu-items-item-selected)))
                    (widget (menubar-state-widget-at state relative)))
               (when widget
                 (if (eq? kind 'enable)
                     ((menubar-builder-set-enabled builder) widget value)
                     ((menubar-builder-set-selected builder) widget value)))))
           changes))))

    ;;--------------------------------------------------------------
    ;; The entry point
    ;;--------------------------------------------------------------

    (define (menubar-bar-builder builder)
      ;; The menu bar's half of `(schemacs ui gtk widget-cache)'s protocol:
      ;; one menu-bar entry is a group, its items are the group's children,
      ;; and the group descriptor is `(KEY NAME START ITEM-WV SLICE
      ;; VECTOR)'. The per-entry classification is this library's own -
      ;; `menu_items' slices and call-data boxes are menu things - but the
      ;; order of the decisions, the group matching and the child planner
      ;; come from the shared cache.
      ;;--------------------------------------------------------------
      (make-bar-builder
       ;; make-group: a fresh entry. The menu bar pools no children, so
       ;; the pool passes through untouched.
       (lambda (group pool)
         (let ((entry (make-menubar-entry
                       (list-ref group 0) (list-ref group 1)
                       (list-ref group 2) (list-ref group 3)
                       (list-ref group 4) #f)))
           (menubar-build-fresh! entry (list-ref group 5) builder)
           (values entry pool)))
       ;; same?: the built range is identical.
       (lambda (state group)
         (equal? (menubar-entry-slice state) (list-ref group 4)))
       ;; patch!: only booleans moved.
       (lambda (state group)
         (let ((new (list-ref group 4)))
           (and (menubar-slice-toggle-only? (menubar-entry-slice state) new)
                (begin
                  (menubar-apply-toggle-changes!
                   state
                   (menubar-toggle-changes (menubar-entry-slice state) new)
                   builder)
                  #t))))
       ;; adopt!: take on the new range, shifting the boxes by the move.
       ;; `menubar-entry-adopt!' answers the unspecified value, so the
       ;; state is returned explicitly - the shared cache keeps states.
       (lambda (state group)
         (menubar-entry-adopt! state
                               (list-ref group 1) (list-ref group 2)
                               (list-ref group 3) (list-ref group 4) #t)
         state)
       ;; reconcile!: the contents changed; rebuild item by item.
       (lambda (state group pool)
         (let* ((old-start (menubar-entry-start state))
                (start (list-ref group 2))
                (plan (menubar-submenu-plan
                       (list-ref group 3) (menubar-entry-state state)
                       (list-ref group 5))))
           (menubar-entry-adopt! state (list-ref group 1) start
                                 (list-ref group 3) (list-ref group 4) #f)
           (set!menubar-entry-state
            state (menubar-materialize! state plan start old-start builder))
           (values state pool)))
       ;; release: the bar keeps no children off it.
       (lambda (state) '())
       ;; group-widgets
       (lambda (state)
         (list (menubar-state-top (menubar-entry-state state))))
       ;; set-bar-children
       (lambda (bar widgets)
         ((menubar-builder-bar-set-children builder) bar widgets))))

    (define (menubar-cache-apply cache bar specs vector builder)
      ;; Bring the bar up to date with SPECS and answer the new cache.
      ;;
      ;; A spec is `(KEY NAME START ITEM-WV SLICE)': the menu-bar key,
      ;; the displayed name, where the entry's `menu_items' range starts,
      ;; the `digest_single_submenu' tree for it and that range of the
      ;; built vector. VECTOR is the whole built `menu_items' vector,
      ;; which is where an item's definition object - its identity - is
      ;; read from.
      ;;
      ;; The order of the decisions - fresh, identical, flags-only,
      ;; reconcile - and the group matching are `bar-cache-apply''s, the
      ;; same code the tool bar's cache runs; this library answers what a
      ;; menu group *is*. The cache stays the plain list of entries the
      ;; rest of this file and `pgtk.scm' read.
      ;;--------------------------------------------------------------
      (let* ((cache* (bar-cache-apply
                      (make-bar-cache
                       (map (lambda (entry)
                              (make-bar-group (menubar-entry-key entry)
                                              (menubar-entry-name entry)
                                              entry))
                            cache)
                       '())
                      bar
                      (map (lambda (spec) (append spec (list vector))) specs)
                      (menubar-bar-builder builder))))
        (map bar-group-state (bar-cache-groups cache*))))

    ))
