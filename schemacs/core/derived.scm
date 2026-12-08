(define-library (schemacs core derived)
  ;; This library mirrors GNU Emacs's `lisp/emacs-lisp/derived.el' - the
  ;; macro a major mode is defined with, and the names it makes.
  ;;
  ;; One thing cannot be transcribed and is named rather than faked.
  ;; Emacs's macro builds its names from the mode's *symbol*: it defines
  ;; `CHILD-map', `CHILD-hook', `CHILD-syntax-table' and
  ;; `CHILD-abbrev-table' by concatenating, which is `derived-mode-map-name'
  ;; and its three siblings. There is no variable registry in this tree -
  ;; the same thing `xdisp.sld' notes about `mode-line-format' resolving a
  ;; symbol to nothing - so a symbol cannot be turned back into a
  ;; variable and the macro cannot invent those names. The caller names
  ;; the keymap and the hook instead, and the mode is defined the same
  ;; way otherwise:
  ;;
  ;;   (define-derived-mode (special-mode #f "Special" special-mode-map
  ;;                                      special-mode-hook)
  ;;     (set!buffer-read-only (current-buffer) #t))
  ;;
  ;; The four name helpers are still here, because they are what the
  ;; names *are* - a mode defined with the naming convention spelled out
  ;; gets the names Emacs would have given it.

  (import
    (scheme base)
    (scheme char)
    ;; `filter` is `remq`'s stand-in in the cycle-breaking branch of
    ;; `derived-mode-all-parents`.
    (only (guile) filter datum->syntax syntax syntax-case syntax->datum)
    (prefix (schemacs keymap) km:)
    (only (schemacs buffer)
          current-local-map kill-all-local-variables major-mode set!major-mode
          set!mode-name use-local-map get-buffer buffer-name buffer-list
          buffer-local-value)
    (only (schemacs command) register-command!)
    ;; `get` and `put` - the symbol properties a mode's parentage and its
    ;; cached parent list live in. `fns.c`'s, and exported from
    ;; `intervals.sld`; that library is below this one.
    (only (schemacs intervals) get put)
    (only (schemacs keymap) keymap-parent set-keymap-parent)
    (only (schemacs subr) delay-mode-hooks merge-ordered-lists
          run-mode-hooks *delayed-after-hook-functions*)
    (only (schemacs search) string-match)
    (only (schemacs syntax) set-syntax-table)
    )

  (export
   define-derived-mode
   derived-mode-abbrev-table-name
   derived-mode-hook-name
   derived-mode-map-name
   derived-mode-syntax-table-name
   ;; `subr.el`'s, placed here because they read a buffer's `major-mode` -
   ;; see the note on them below.
   derived-mode-p provided-mode-derived-p derived-mode-all-parents
   buffer-match-p match-buffers
   derived-mode-set-parent derived-mode-add-parents derived-mode--flush
   )

  (begin

    (define (derived-mode-map-name mode)
      ;; GNU Emacs's `derived-mode-map-name' (derived.el): the symbol
      ;; MODE's keymap is named by - `foo-mode' gives `foo-mode-map'.
      ;;--------------------------------------------------------------
      (string->symbol (string-append (symbol->string mode) "-map")))

    (define (derived-mode-hook-name mode)
      ;; GNU Emacs's `derived-mode-hook-name' (derived.el): "The hook
      ;; will be named `foo-mode-hook'" for `foo-mode'.
      ;;--------------------------------------------------------------
      (string->symbol (string-append (symbol->string mode) "-hook")))

    (define (derived-mode-syntax-table-name mode)
      ;; GNU Emacs's `derived-mode-syntax-table-name' (derived.el).
      ;;--------------------------------------------------------------
      (string->symbol (string-append (symbol->string mode) "-syntax-table")))

    (define (derived-mode-abbrev-table-name mode)
      ;; GNU Emacs's `derived-mode-abbrev-table-name' (derived.el).
      ;;--------------------------------------------------------------
      (string->symbol (string-append (symbol->string mode) "-abbrev-table")))

    ;;----------------------------------------------------------------
    ;; `derived-mode-p' and the parentage it reads
    ;; (`subr.el:2984-3160')
    ;;----------------------------------------------------------------
    ;;
    ;; **Placement departure.** These six are `subr.el`'s, not
    ;; `derived.el`'s. They live here because `subr` cannot see a buffer -
    ;; this tree's `major-mode` is `buffer.c`'s and lives in `(schemacs
    ;; editor buffer)` - and this library already imports that one. It is
    ;; the same seam `locate-file-internal` took into `fileio.sld`: the
    ;; library that holds the primitives the function is built on.
    ;;
    ;; What they are for: `cl-indent.el` asks `(derived-mode-p
    ;; 'emacs-lisp-mode)` twice, and `derived-mode-p` is also how
    ;; `define-derived-mode`'s parentage becomes visible to anything at
    ;; all. Emacs records it with `(put CHILD 'derived-mode-parent
    ;; PARENT)' at definition time, caches the transitive answer, and
    ;; flushes the cache when a mode gains a parent later - that cache is
    ;; the whole reason this is more than a `while' loop over `get'.

    (define (derived-mode--flush mode)
      ;; GNU Emacs's `derived-mode--flush' (`subr.el:3138'): drop MODE's
      ;; cached parent list, and do the same for every mode that named it
      ;; a parent - their cached answers are derived from this one's.
      ;;--------------------------------------------------------------
      (put mode 'derived-mode--all-parents #f)
      (let ((followers (get mode 'derived-mode--followers)))
        (when followers
          (put mode 'derived-mode--followers #f)
          (for-each derived-mode--flush followers))))

    (define (derived-mode-set-parent mode parent)
      ;; GNU Emacs's `derived-mode-set-parent' (`subr.el:3133'):
      ;; "Declare PARENT to be the parent of MODE."
      ;;--------------------------------------------------------------
      (put mode 'derived-mode-parent parent)
      (derived-mode--flush mode))

    (define (derived-mode-copy-mode-class child parent)
      ;; `define-derived-mode`'s "Identify special modes" step
      ;; (`derived.el:263`): a child inherits its parent's `mode-class'
      ;; property, which is how `special-mode` marks dired, Help, the
      ;; completion list and `*Backtrace*'. It runs where Emacs's
      ;; expansion runs it - inside the mode function, after the parent
      ;; has run - because a parent's property can be set after the
      ;; child's definition.
      ;;--------------------------------------------------------------
      (when (and parent (symbol? parent))
        (let ((class (get parent 'mode-class)))
          (when class (put child 'mode-class class)))))

    (define (derived-mode-add-parents mode extra-parents)
      ;; GNU Emacs's `derived-mode-add-parents' (`subr.el:3141'): "Add
      ;; EXTRA-PARENTS to the parents of MODE. Declares the parents of
      ;; MODE to be its main parent (as defined in `define-derived-mode')
      ;; plus EXTRA-PARENTS, which should be a list of symbols."
      ;;--------------------------------------------------------------
      (put mode 'derived-mode-extra-parents extra-parents)
      (derived-mode--flush mode))

    (define (derived-mode-all-parents mode . args)
      ;; GNU Emacs's `derived-mode-all-parents' (`subr.el:3048'): "Return
      ;; all the parents of MODE, starting with MODE."
      ;;
      ;; The second argument is `known-children', for the recursion's own
      ;; use - what stops a cycle in the hierarchy from looping for ever.
      ;;--------------------------------------------------------------
      (let ((known-children (if (pair? args) (car args) '()))
            (ps (get mode 'derived-mode--all-parents)))
        (cond
         (ps ps)
         ((memq mode known-children)
          ;; "These things happen, better not get all worked up about it.
          ;; But do try to return something meaningful."
          (memq mode (reverse known-children)))
         (else
          (let* ((new-children (cons mode known-children))
                 (get-all-parents
                  (lambda (parent)
                    ;; "Can't use `cl-lib' here (nor `gv'):-(" - the
                    ;; follower bookkeeping: PARENT remembers that MODE
                    ;; derived from it, so a later `derived-mode-set-parent'
                    ;; on PARENT can flush MODE's cached answer.
                    (let ((followers (get parent 'derived-mode--followers)))
                      (unless (and followers (memq mode followers))
                        (put parent 'derived-mode--followers
                             (cons mode (or followers '())))))
                    (derived-mode-all-parents parent new-children)))
                 ;; "(let ((alias (symbol-function mode))) (and (symbolp
                 ;; alias) alias))" - a mode that is an alias, its
                 ;; function cell holding another *symbol*. There are no
                 ;; function cells here, so a mode is never an alias.
                 (parent (get mode 'derived-mode-parent))
                 (extras (get mode 'derived-mode-extra-parents))
                 (all-parents
                  (merge-ordered-lists
                   (cons (if (and parent
                                  (not (and (pair? extras)
                                            (memq parent extras))))
                             (get-all-parents parent)
                             #f)
                         (if (pair? extras)
                             (map get-all-parents extras)
                             '())))))
            (if (and (memq mode all-parents) known-children)
                ;; "Cache the result unless it was affected by
                ;; `known-children' because of a cycle."
                (cons mode (filter (lambda (x) (not (eq? x mode)))
                                   all-parents))
                (put mode 'derived-mode--all-parents
                     (cons mode all-parents))))))))

    (define (provided-mode-derived-p mode modes . old-modes)
      ;; GNU Emacs's `provided-mode-derived-p' (`subr.el:3105'): "Non-nil
      ;; if MODE is derived from a mode that is a member of the list
      ;; MODES. MODES can also be a single mode instead of a list."
      ;;
      ;; Answers the matching *mode symbol*, as Emacs does, and `#f' for
      ;; Elisp's nil.
      ;;--------------------------------------------------------------
      (let* ((modes (cond ((pair? old-modes) (cons modes old-modes))
                          ((or (pair? modes) (null? modes)) modes)
                          (else (list modes))))
             (ps (derived-mode-all-parents mode)))
        (let loop ((ms modes))
          (cond ((null? ms) #f)
                ((memq (car ms) ps) (car ms))
                (else (loop (cdr ms)))))))

    (define (buffer-match-p condition buffer-or-name . args)
      ;; GNU Emacs's `buffer-match-p' (`subr.el:7976'): "Return non-nil if
      ;; BUFFER-OR-NAME matches CONDITION."
      ;;
      ;; **Placement departure**: `subr.el`'s, and it cannot live in
      ;; `subr.scm` - it needs `get-buffer` and `buffer-name`
      ;; (`buffer.c`'s, which `subr` cannot import) and
      ;; `provided-mode-derived-p`, which is above it. This library has
      ;; all three, so it lives here, the same seam `locate-file-internal`
      ;; took into `fileio.sld`.
      ;;
      ;; The conditions are the C's: `t', a regexp string, a predicate, or
      ;; a cons whose car is `category', `this-command', `major-mode',
      ;; `derived-mode', `not', `or' or `and'. The predicate arm's
      ;; `wrong-number-of-arguments' retry (the C's compatibility hack for
      ;; predicates of one argument) is not carried - every predicate here
      ;; is called with the buffer and ARGS, and a wrong arity is a bug -
      ;; and with it `buffer-match-p--past-warnings'.
      ;;--------------------------------------------------------------
      (let ((buffer (get-buffer buffer-or-name)))
        (define (match conditions)
          (let loop ((rest conditions))
            (cond
             ((null? rest) #f)
             ((match-1 (car rest)) #t)
             (else (loop (cdr rest))))))

        (define (match-1 condition)
          (cond
           ((eq? condition #t) #t)
           ((eq? condition 't) #t)
           ((string? condition)
            (and (string-match condition (buffer-name buffer)) #t))
           ((procedure? condition)
            (apply condition buffer-or-name args))
           ((pair? condition)
            (case (car condition)
              ((category)
               (eq? (let ((a (and (pair? args) (car args))))
                      (and (pair? a) (cdr (assq 'category (car a)))))
                    (cdr condition)))
              ((this-command) #f)          ; nothing here sets `this-command'
                                             ; for a display action
              ((major-mode)
               (eq? (buffer-local-value buffer 'major-mode 'fundamental-mode)
                    (cdr condition)))
              ((derived-mode)
               (provided-mode-derived-p
                (buffer-local-value buffer 'major-mode 'fundamental-mode)
                (cdr condition)))
              ;; Emacs's `(`(not . ,cond) (not (funcall match cond)))':
              ;; the cdr is a *list* of conditions and `match' is the
              ;; OR over a list. Passing the list to `match-1' - which
              ;; is what this did until 2026-11-25 - asked `case' about
              ;; a cons and answered #f, so every `(not ...)' condition
              ;; was *true*. `show-paren-predicate`'s default,
              ;; `(not (derived-mode . special-mode))`, therefore held in
              ;; the special-mode buffers it exists to exclude - how this
              ;; was found.
              ((not) (not (match (cdr condition))))
              ((or) (match (cdr condition)))
              ((and)
               (let loop ((cs (cdr condition)))
                 (cond ((null? cs) #t)
                       ((match-1 (car cs)) (loop (cdr cs)))
                       (else #f))))
              (else #f)))
           (else #f)))

        (match-1 condition)))

    (define (match-buffers condition . args)
      ;; GNU Emacs's `match-buffers' (`subr.el:8047'): "Return a list of
      ;; buffers that match CONDITION, or nil if none match."
      ;;--------------------------------------------------------------
      (let ((buffers (if (pair? args) (car args) #f))
            (args (if (pair? args) (cdr args) '())))
        (let loop ((rest (or buffers (buffer-list))) (acc '()))
          (cond ((null? rest) (reverse acc))
                (else
                 (loop (cdr rest)
                       (if (apply buffer-match-p condition
                                  (get-buffer (car rest))
                                  args)
                           (cons (car rest) acc)
                           acc)))))))

    (define (derived-mode-p modes . old-modes)
      ;; GNU Emacs's `derived-mode-p' (`subr.el:3123'): "Return non-nil if
      ;; the current major mode is derived from one of MODES. MODES
      ;; should be a list of symbols or a single mode symbol instead of a
      ;; list."
      ;;--------------------------------------------------------------
      (provided-mode-derived-p (major-mode)
                               (if (pair? old-modes)
                                   (cons modes old-modes)
                                   modes)))

    ;;----------------------------------------------------------------
    ;; `define-derived-mode` - the expansion machinery
    ;;----------------------------------------------------------------
    ;;
    ;; The expansion is built as *data* and emitted with two lexical
    ;; contexts, the call site's for everything the caller wrote and this
    ;; library's for everything the macro introduces.  A `quasisyntax`
    ;; template cannot be used here: this Guile expands one that appears
    ;; inside a `define-syntax` transformer (or a procedure reached only
    ;; from one) with pattern-variable-only rules and refuses the
    ;; lexical variables such a template needs (measured: "source
    ;; expression failed to match any pattern in form (quasisyntax
    ;; ...)").
    ;;--------------------------------------------------------------

    (define %define-derived-mode-user-tag
      (list 'define-derived-mode-user))

    (define (%define-derived-mode-user form)
      ;; Mark FORM as the caller's syntax.  Emitted with the call
      ;; site's context, so its identifiers resolve there.
      (cons %define-derived-mode-user-tag form))

    (define (%define-derived-mode-emit lib form)
      ;; Emit DATA, a tree of symbols (this library's identifiers),
      ;; user-marked syntax objects (the caller's), and literals.
      (cond ((and (pair? form) (eq? (car form) %define-derived-mode-user-tag))
             (cdr form))
            ((symbol? form) (datum->syntax lib form))
            ((pair? form) (cons (%define-derived-mode-emit lib (car form))
                                (%define-derived-mode-emit lib (cdr form))))
            (else form)))

    (define (%define-derived-mode-syntax->list stx)
      ;; A syntax object that is a proper list, as a list of syntax
      ;; objects.  Guile has `syntax->list` but does not export it from
      ;; `(guile)`; easy-mmode.scm writes the same helper.
      (let loop ((s stx) (out '()))
        (syntax-case s ()
          (() (reverse out))
          ((a . d) (loop (syntax d) (cons (syntax a) out)))
          (_ (reverse out)))))

    (define (%define-derived-mode-expand stx)
      ;; GNU Emacs's `define-derived-mode' (derived.el:114): "Create a
      ;; new mode CHILD which is a variant of an existing mode PARENT."
      ;;
      ;; The header is this tree's - `(CHILD PARENT NAME MAP HOOK
      ;; [SYNTAX-TABLE])`, because a template cannot make a name - and
      ;; the body is Emacs's: an optional docstring, keyword pairs in
      ;; any order, then the body forms.
      ;;
      ;; Keywords read: `:group`, `:syntax-table`, `:after-hook`,
      ;; `:interactive`.  `:abbrev-table` is not carried (its table is
      ;; abbrev.scm's and importing it here would close a cycle through
      ;; easy-mmode); a call that passes a non-nil one signals.
      ;;
      ;; `:interactive` defaults to true, as in Emacs; our modes are
      ;; registered commands and a `:interactive nil` mode is not.
      ;;--------------------------------------------------------------
      (syntax-case stx ()
        ((_ header body ...)
         (let* ((header-list
                 (%define-derived-mode-syntax->list (syntax header)))
                (body-list
                 (%define-derived-mode-syntax->list (syntax (body ...)))))
           (unless (and header-list
                        (or (= (length header-list) 5)
                            (= (length header-list) 6)))
             (error "define-derived-mode: expected (CHILD PARENT NAME MAP HOOK [SYNTAX])"))
           (let ((child (list-ref header-list 0))
                 (parent (list-ref header-list 1))
                 (name (list-ref header-list 2))
                 (keymap (list-ref header-list 3))
                 (hook (list-ref header-list 4))
                 (syntax-table (if (= (length header-list) 6)
                                   (list-ref header-list 5)
                                   (syntax #f))))
             ;; The docstring is the first body form when it is a string.
             (let* ((docstring
                     (and (pair? body-list)
                          (string? (syntax->datum (car body-list)))
                          (car body-list)))
                    (rest (if docstring (cdr body-list) body-list))
                    (group (syntax #f))
                    (after (syntax #f))
                    (interactive #t))
               ;; The keyword pairs, Emacs's order-anywhere form.
               (let loop ((forms rest))
                 (cond
                  ((and (pair? forms) (pair? (cdr forms))
                        (let ((key (syntax->datum (car forms))))
                          (and (symbol? key)
                               (memq key '(:group :syntax-table
                                           :abbrev-table :after-hook
                                           :interactive)))))
                   (let ((key (syntax->datum (car forms)))
                         (value (cadr forms)))
                     (case key
                       ((:group) (set! group value))
                       ((:syntax-table)
                        (let ((datum (syntax->datum value)))
                          (set! syntax-table
                                (if (or (eq? datum #f) (null? datum)
                                        (eq? datum 'nil))
                                    (syntax #f)
                                    value))))
                       ((:after-hook) (set! after value))
                       ((:interactive)
                        (let ((datum (syntax->datum value)))
                          (set! interactive
                                (not (or (eq? datum #f) (null? datum))))))
                       ((:abbrev-table)
                        (let ((datum (syntax->datum value)))
                          (unless (or (eq? datum #f) (null? datum))
                            (error "define-derived-mode: :abbrev-table is not carried"))))))
                   (loop (cddr forms)))
                  (else
                   (let* ((U %define-derived-mode-user)
                          (lib (datum->syntax (syntax stx)
                                              'define-derived-mode-lib))
                          (q (lambda (form) (list 'quote form)))
                          (lambda-body
                           (append
                            (list
                             (list 'if
                                   (list 'and (U parent)
                                         (list 'not
                                               (list 'eq?
                                                     (q (U parent))
                                                     (q 'fundamental-mode))))
                                   (list (U parent))
                                   (list 'kill-all-local-variables))
                             (list 'set!major-mode (q (U child)))
                             (list 'set!mode-name (U name))
                             (list 'derived-mode-copy-mode-class
                                   (q (U child))
                                   (q (U parent)))
                             (list 'when
                                   (list 'and (U parent)
                                         (list 'not
                                               (list 'keymap-parent (U keymap))))
                                   (list 'set-keymap-parent
                                         (U keymap)
                                         (list 'current-local-map)))
                             (list 'use-local-map (U keymap)))
                            (if (eq? (syntax->datum syntax-table) #f)
                                '()
                                (list (list 'when (U syntax-table)
                                            (list 'set-syntax-table (U syntax-table)))))
                            (map U forms)))
                          (define-form
                           (cons 'define
                                 (cons
                                  (list (U child))
                                  (append
                                   (if docstring (list (U docstring)) '())
                                  (list (list 'delay-mode-hooks
                                              (append (list 'lambda '())
                                                      lambda-body)))
                                  (if (eq? (syntax->datum after) #f)
                                      '()
                                      (list (list '*delayed-after-hook-functions*
                                                  (list 'cons
                                                        (list 'lambda '() (U after))
                                                        (list '*delayed-after-hook-functions*)))))
                                  (list (list 'run-mode-hooks (U hook)))))))
                          (expansion
                           (append
                            (list
                             (list 'derived-mode-set-parent
                                   (q (U child))
                                   (list 'if
                                         (list 'eq? (q (U parent))
                                               (q 'fundamental-mode))
                                         #f
                                         (q (U parent)))))
                            (if (eq? (syntax->datum group) #f)
                                '()
                                (list (list 'put
                                            (q (U child))
                                            (q 'custom-mode-group)
                                            (U group))))
                            (list define-form)
                            (if interactive
                                (list (list 'register-command! (U child) #f))
                                '()))))
                     (%define-derived-mode-emit
                      lib
                      (cons 'begin expansion))))))))))))

    (define-syntax define-derived-mode
      (lambda (stx) (%define-derived-mode-expand stx)))

    ))