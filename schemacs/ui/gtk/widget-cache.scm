(define-library (schemacs ui gtk widget-cache)
  ;; The cache that keeps a *bar* of widgets up to date without rebuilding
  ;; it, and the reconciliation that makes that incremental. It is the
  ;; common core of the menu bar (`menubar-cache.scm') and the tool bar
  ;; (`toolbar-cache.scm'): both are a list of named groups of child
  ;; widgets, both are compared against what was built last time, and both
  ;; move the widgets that are still current rather than making new ones.
  ;;
  ;; **This is a performance departure from GNU Emacs.** `set_frame_menubar'
  ;; recreates the whole menu (`xmenu.c:1082') and `update_frame_tool_bar'
  ;; walks its items positionally, reusing a `GtkToolItem' only when
  ;; `xg_tool_item_stale_p' says the item at that position still matches
  ;; (`gtkutil.c:5712'). In C that is cheap; here every GObject call crosses
  ;; guile-gi at a few milliseconds, so rebuilding a 347-slot menu measured
  ;; **1842 ms per `C-x o'**. The cache is per *group* (one menu-bar entry;
  ;; the tool bar is one group) and classifies a group four ways:
  ;;
  ;;  * its fingerprint is identical - the widgets are current;
  ;;  * only patchable flags moved (`enabled', `selected') - patch those
  ;;    widgets in place;
  ;;  * the contents changed - reconcile child by child, keeping the
  ;;    widget of every child that is still there, whatever moved;
  ;;  * the group is new, renamed, or regained its display after leaving
  ;;    the bar - build it, reusing any child the *pool* still holds.
  ;;
  ;; The pool is the other half of the idea and the reason it is shared:
  ;; a child that leaves the bar is not destroyed, it is remembered, so a
  ;; configuration that comes back - the main tool bar after isearch, a
  ;; submenu that disappeared - is rebuilt from the widgets it already
  ;; had. It is a per-bar list, newest first, deduplicated by key and
  ;; capped, because a child is only worth keeping while its key can
  ;; recur. **Reusing a child is also a crossing saved**: a tool-bar
  ;; button is a constructor, a style class, an image, a label and an
  ;; `activate' connection - five or more guile-gi calls - while a pooled
  ;; one is a single `gtk_toolbar_insert'.
  ;;
  ;; **The bridge is the cost this exists to avoid, and it is measured.**
  ;; A guile-gi call on this machine costs 3-5 ms (the widget accessors
  ;; 3.2, `gtk_widget_queue_draw' 3.6; the same C functions through
  ;; `dynamic-func' cost 0.0003 ms, which is why the display flush and
  ;; the pango drawing are FFI). Rebuilding the menu bar's 347 slots -
  ;; a constructor and several setters each, every one a crossing -
  ;; measured 1842 ms and made a single `C-x o' take 2053 ms; a click
  ;; that forced both bars to rebuild measured 2.86 s, with 76% of the
  ;; profile inside guile-gi's GOOPS dispatch (`class-precedence-list').
  ;; So the cache's job is to decide *in Scheme* which widgets actually
  ;; differ and cross the bridge only for those: a group whose
  ;; fingerprint is identical costs zero crossings, and a flag-only
  ;; change costs one `set-sensitive' per item that changed rather than
  ;; a rebuild. The comparison must therefore be data on this side of the
  ;; bridge.
  ;;
  ;; The library knows nothing about Gtk or Lisp structures. All widget
  ;; work goes through a `<bar-builder>' of procedures supplied by the
  ;; front end, and the group's own data (the built `menu_items' slice,
  ;; the tool-bar item vector) is passed through untouched, so each bar
  ;; keeps its Emacs-shaped representation while sharing this logic.
  ;;
  ;; Named departures, all consequences of reusing widgets:
  ;;
  ;;  * matching is by identity, not position, so an item that moves is
  ;;    the same item - `xg_tool_item_stale_p' would rebuild it;
  ;;  * a pooled child is reused even though a fresh one could have a
  ;;    different widget identity; the picture is the same;
  ;;  * a group rename rebuilds its shell but may reuse its children
  ;;    when the builder's `make-group' plans from the pool.

  (import (scheme base))

  (export
   ;; the front end's half
   <bar-builder> bar-builder? make-bar-builder
   bar-builder-make-group bar-builder-same? bar-builder-patch!
   bar-builder-adopt! bar-builder-reconcile! bar-builder-release
   bar-builder-group-widgets bar-builder-set-bar-children
   ;; a child the cache can move between configurations
   <cache-child> cache-child? make-cache-child
   cache-child-key cache-child-data
   ;; what the bar's cache is made of
   <bar-group> bar-group? make-bar-group bar-group-key bar-group-name
   bar-group-state
   <bar-cache> bar-cache? make-bar-cache empty-bar-cache
   bar-cache-groups bar-cache-pool
   bar-cache-group bar-cache-group-state
   ;; the pieces a front end's reconciler calls
   cache-pool-take cache-pool-add cache-plan
   bar-cache-apply)

  (begin

    (define-record-type <bar-builder>
      (make-bar-builder make-group same? patch! adopt! reconcile! release
                        group-widgets set-bar-children)
      bar-builder?
      (make-group      bar-builder-make-group)
      (same?           bar-builder-same?)
      (patch!          bar-builder-patch!)
      (adopt!          bar-builder-adopt!)
      (reconcile!      bar-builder-reconcile!)
      (release         bar-builder-release)
      (group-widgets   bar-builder-group-widgets)
      (set-bar-children bar-builder-set-bar-children))
    ;; ^ The front end's procedures. Every one takes the group's *state*
    ;; (opaque to this library) and the group descriptor it is being
    ;; brought up to date with:
    ;;
    ;;  `MAKE-GROUP GROUP POOL' answers `(VALUES STATE POOL')': a fresh
    ;;     build - the group was absent, renamed, or is being built for
    ;;     the first time. It may take children from POOL.
    ;;  `SAME? STATE GROUP' answers whether the group's fingerprint is
    ;;     unchanged, so there is no widget work at all.
    ;;  `PATCH! STATE GROUP' answers whether a flag-only change was
    ;;     applied in place; #f means the contents changed.
    ;;  `ADOPT! STATE GROUP' takes on the new build's data (indexes,
    ;;     names, objects) and answers the state to keep. Called after
    ;;     SAME? and PATCH!.
    ;;  `RECONCILE! STATE GROUP POOL' rebuilds the group when the
    ;;     contents changed, answering `(VALUES STATE POOL')'.
    ;;  `RELEASE STATE' answers the children of a group that is leaving
    ;;     the bar, to be pooled.
    ;;  `GROUP-WIDGETS STATE' answers the widgets the group displays, in
    ;;     order; the bar's children are all groups' answers appended.
    ;;  `SET-BAR-CHILDREN BAR WIDGETS' makes the bar show WIDGETS.

    (define-record-type <cache-child>
      (make-cache-child key data)
      cache-child?
      (key  cache-child-key)
      (data cache-child-data))
    ;; ^ KEY is what two builds must agree on for the same widget to be
    ;; reused; DATA is whatever the front end needs to move it.

    (define-record-type <bar-group>
      (make-bar-group key name state)
      bar-group?
      (key   bar-group-key)
      (name  bar-group-name)
      (state bar-group-state))
    ;; ^ One displayed group: the bar key, the displayed name (a rename
    ;; invalidates the shell), and the front end's state.

    (define-record-type <bar-cache>
      (make-bar-cache groups pool)
      bar-cache?
      (groups bar-cache-groups)
      (pool   bar-cache-pool))
    ;; ^ GROUPS are in display order; POOL is the children that left the
    ;; bar, newest first.

    (define empty-bar-cache (make-bar-cache '() '()))

    (define (bar-cache-group cache key)
      ;; The displayed group for KEY, or #f.
      ;;--------------------------------------------------------------
      (let loop ((rest (bar-cache-groups cache)))
        (cond ((null? rest) #f)
              ((equal? (bar-group-key (car rest)) key) (car rest))
              (else (loop (cdr rest))))))

    (define (bar-cache-group-state cache key)
      ;; The state of the displayed group for KEY, or #f.
      ;;--------------------------------------------------------------
      (let ((group (bar-cache-group cache key)))
        (and group (bar-group-state group))))

    (define (bar-group-remove groups key)
      ;; GROUPS without the first group whose key is KEY.
      ;;--------------------------------------------------------------
      (let loop ((rest groups) (acc '()))
        (cond ((null? rest) (reverse acc))
              ((equal? (bar-group-key (car rest)) key)
               (append (reverse acc) (cdr rest)))
              (else (loop (cdr rest) (cons (car rest) acc))))))

    ;;--------------------------------------------------------------
    ;; The pool
    ;;--------------------------------------------------------------

    (define *cache-pool-limit* 512)
    ;; ^ A bar's children are bounded in practice (a menu bar's items, a
    ;; tool bar's buttons, times a few configurations). The cap keeps a
    ;; program that churns its menus from holding proxies for ever.

    (define (cache-pool-take pool key)
      ;; The first child in POOL whose key is KEY, removed - answers
      ;; `(VALUES CHILD POOL')', CHILD #f when there is none.
      ;;--------------------------------------------------------------
      (let loop ((rest pool) (before '()))
        (cond ((null? rest) (values #f pool))
              ((equal? (cache-child-key (car rest)) key)
               (values (car rest) (append (reverse before) (cdr rest))))
              (else (loop (cdr rest) (cons (car rest) before))))))

    (define (cache-pool-without pool key)
      (let loop ((rest pool) (acc '()))
        (cond ((null? rest) (reverse acc))
              ((equal? (cache-child-key (car rest)) key)
               (loop (cdr rest) acc))
              (else (loop (cdr rest) (cons (car rest) acc))))))

    (define (cache-pool-add pool children)
      ;; Add freshly released CHILDREN in front of POOL. A child with the
      ;; same key as one already there replaces it: the newer widget is
      ;; the one whose position and recorded state are current, and the
      ;; older is a duplicate that would only be recycled again.
      ;;--------------------------------------------------------------
      (let loop ((rest children) (acc pool))
        (if (null? rest)
            (let trim ((acc acc) (n 0))
              (cond ((null? acc) '())
                    ((>= n *cache-pool-limit*) '())
                    (else (cons (car acc) (trim (cdr acc) (+ n 1))))))
            (let ((child (car rest)))
              (loop (cdr rest)
                    (cons child
                          (cache-pool-without acc (cache-child-key child))))))))

    ;;--------------------------------------------------------------
    ;; The child plan
    ;;--------------------------------------------------------------

    (define (cache-plan descriptors pool)
      ;; The ordered build instructions for a group's children: `(reuse
      ;; CHILD PAYLOAD...)' for one whose widget is in POOL, and `(create
      ;; PAYLOAD...)' for one that must be made - the payload spliced, so
      ;; the step reads like the flat plan it describes. Answers `(VALUES
      ;; PLAN POOL')'.
      ;;
      ;; A descriptor is `(KEY CREATE-ONLY? . PAYLOAD)'. CREATE-ONLY?
      ;; expresses the shapes a pool must not answer - a child whose
      ;; identity is only its name, or one whose new widget must join a
      ;; radio group of a widget before it.
      ;;
      ;; **Nothing here touches a widget.** The whole plan is data, so a
      ;; group whose children are all reused is planned without crossing
      ;; the guile-gi bridge at all; the builder does the crossings, and
      ;; only for the children this plan says to move or make.
      ;;--------------------------------------------------------------
      (let loop ((rest descriptors) (pool pool) (plan '()))
        (if (null? rest)
            (values (reverse plan) pool)
            (let* ((descriptor (car rest))
                   (key (car descriptor))
                   (create-only? (cadr descriptor))
                   (payload (cddr descriptor)))
              (if create-only?
                  (loop (cdr rest) pool (cons (cons 'create payload) plan))
                  (call-with-values
                   (lambda () (cache-pool-take pool key))
                   (lambda (hit pool*)
                     (loop (cdr rest) pool*
                           (cons (if hit
                                     (cons 'reuse (cons hit payload))
                                     (cons 'create payload))
                                 plan)))))))))

    ;;--------------------------------------------------------------
    ;; The bar
    ;;--------------------------------------------------------------

    (define (bar-group-widget-list groups builder)
      (if (null? groups)
          '()
          (apply append
                 (map (lambda (group)
                        ((bar-builder-group-widgets builder)
                         (bar-group-state group)))
                      groups))))

    (define (bar-cache-apply cache bar descriptors builder)
      ;; Bring BAR up to date with DESCRIPTORS and answer the new cache.
      ;;
      ;; A descriptor is `(KEY NAME . DATA)': the group's key, the name
      ;; it displays, and whatever the builder's procedures need. The
      ;; cache's previous groups match by key; a group that is not named
      ;; in DESCRIPTORS leaves the bar and its children are released to
      ;; the pool.
      ;;--------------------------------------------------------------
      (let loop ((rest descriptors)
                 (old (bar-cache-groups cache))
                 (new '())
                 (pool (bar-cache-pool cache)))
        (if (null? rest)
            (let ((pool (let release ((groups old) (pool pool))
                          (if (null? groups)
                              pool
                              (release (cdr groups)
                                       (cache-pool-add
                                        pool
                                        ((bar-builder-release builder)
                                         (bar-group-state (car groups)))))))))
              ((bar-builder-set-bar-children builder) bar
               (bar-group-widget-list (reverse new) builder))
              (make-bar-cache (reverse new) pool))
            (let* ((descriptor (car rest))
                   (key (car descriptor))
                   (name (cadr descriptor))
                   (group (let find ((groups old))
                            (cond ((null? groups) #f)
                                  ((equal? (bar-group-key (car groups)) key)
                                   (car groups))
                                  (else (find (cdr groups)))))))
              (cond
               ;; A key the bar did not have, or a different label - the
               ;; old shell cannot be reused, but its children can.
               ((or (not group)
                    (not (equal? name (bar-group-name group))))
                (let ((pool (if group
                                (cache-pool-add
                                 pool
                                 ((bar-builder-release builder)
                                  (bar-group-state group)))
                                pool)))
                  (call-with-values
                   (lambda ()
                     ((bar-builder-make-group builder) descriptor pool))
                   (lambda (state pool*)
                     (loop (cdr rest) (bar-group-remove old key)
                           (cons (make-bar-group key name state) new)
                           pool*)))))
               ;; Identical, or only patchable flags: nothing moves. **This
               ;; is the path the cache exists for.** SAME? decides from
               ;; the group's fingerprint - Scheme data, no widget read -
               ;; and PATCH! crosses the bridge once per flag that is
               ;; actually different (a `set-sensitive' call), where a
               ;; rebuild would cross it hundreds of times.
               ((or ((bar-builder-same? builder) (bar-group-state group)
                     descriptor)
                    ((bar-builder-patch! builder) (bar-group-state group)
                     descriptor))
                (loop (cdr rest) (bar-group-remove old key)
                      (cons (make-bar-group
                             key name
                             ((bar-builder-adopt! builder)
                              (bar-group-state group) descriptor))
                            new)
                      pool))
               ;; The contents changed: reconcile child by child. Only
               ;; the children the plan says are moved or made; a child
               ;; whose key is in the pool is reused, and the group's
               ;; final widget list goes to the bar in one `set-children'
               ;; crossing, not one crossing per child.
               (else
                (call-with-values
                 (lambda ()
                   ((bar-builder-reconcile! builder) (bar-group-state group)
                    descriptor pool))
                 (lambda (state pool*)
                   (loop (cdr rest) (bar-group-remove old key)
                         (cons (make-bar-group key name state) new)
                         pool*)))))))))

    ))
