(define-library (schemacs buffer)
  ;; This library mirrors GNU Emacs's `buffer.c': the *buffers* as a
  ;; collection - which ones exist, what they are called, which one is
  ;; current, making one and killing one - and the slots that belong to a
  ;; buffer without being part of its text.
  ;;
  ;; **The record is here**, and that is the one thing this library has
  ;; that it did not: `buffer.h`'s `struct buffer`, with `BUF_PT`,
  ;; `BUF_BEG`, `BUF_Z`, `BUF_MARKERS` and the rest of that header's
  ;; macros over it. It was `(schemacs editor engine)`'s, because the
  ;; engine was BELOW this library and the record is what everything
  ;; touches; the engine is built on this library now, so `buffer.c`'s own
  ;; functions work on the record rather than through a second set of
  ;; accessors. What comes back the other way arrives through the seams
  ;; beside them - see the notes on those.
  ;;
  ;; What it does not mirror, because another library already does:
  ;;
  ;;  * the text, the gap and the edits - `buffer.c`'s own text is in
  ;;    `insdel.c`, which is `(schemacs editor engine)`. A buffer here *is*
  ;;    a `<buffer>': there is no wrapper record, exactly as there is
  ;;    no second struct in Emacs. `BUFFERP' (`buffer.h:757') is `bufferp'.
  ;;  * the markers and the undo list - `marker.c' and the undo half of
  ;;    `buffer.c', also the engine's. The record holds the marker chain
  ;;    and the undo list; the operations on them are the engine's.
  ;;  * `current-buffer' *maintained* by the window code: in Emacs it is
  ;;    `window.c''s `set_buffer_internal' that sets `current_buffer' when
  ;;    a window is selected or a buffer displayed. Ours is
  ;;    `(schemacs frame)''s `CURRENT-EDITOR', which asks the echo
  ;;    area and then the selected window, and this library only adds the
  ;;    dynamic override that `SET-BUFFER' needs on top of it.
  ;;
  ;; Two decisions worth stating, because Emacs decides them differently:
  ;;
  ;;  * **The buffer-local slots are a table beside the buffer, not fields
  ;;    of it.** Emacs keeps `keymap' and `local_var_alist' inside the
  ;;    buffer struct, so that the collector can see them and so that
  ;;    reaching them is a field read. The engine is a large and tested
  ;;    library, and a keymap is a management concern rather than a text
  ;;    one, so the slots live in a weak table keyed by the buffer -
  ;;    `MAKE-WEAK-KEY-HASH-TABLE' - weak because a table that held its
  ;;    keys strongly would keep every killed buffer alive
  ;;    forever. They move into the record when the local-variable
  ;;    machinery is next opened; the record itself is here now.
  ;;  * **Names.** Where Emacs has a *function*, this library uses its
  ;;    name - `GET-BUFFER', `KILL-BUFFER', `SET-BUFFER', `OTHER-BUFFER'
  ;;    and the rest - so that Elisp reads the same here. Where Emacs has
  ;;    only a *variable* (`buffer-read-only', `default-directory',
  ;;    `buffer-local-keymap' has no function either) the accessor is
  ;;    named after the variable with this tree's `?' and `SET!' spelling,
  ;;    and the docstring says which variable it is.
  ;;
  ;; See LAYOUT-PLAN.txt for the rule this library is a step of.

  (import
    (only (schemacs core gv) gv-define-simple-setter)
    (scheme base)
    (scheme char)
    ;; `getcwd' is what `default-directory' answers with when there is no
    ;; buffer and no frame to ask - Emacs's global value of the variable.
    ;; `sort' is what `overlays-at' orders by priority with. It is in
    ;; `(guile)' as well as `(srfi 1)', and this library already reaches
    ;; into `(guile)' for `getcwd'.
    ;; The buffer's side tables - its slots and its overlays - are held
    ;; weakly, keyed by the buffer: see the note in the header. Guile's own
    ;; weak table, a key held weakly and a value held strongly.
    (only (guile)
          caddr getcwd sort
          make-hash-table make-weak-key-hash-table
          hashq-ref hashq-set! hashq-remove!)
    (only (scheme write) display)
    ;; The buffer's text - GNU Emacs's `struct buffer_text', the `text'
    ;; field of the record below. `NEW-BUFFER-TEXT' is what
    ;; `allocate_buffer' allocates, and the other three are the `BEG' and
    ;; `Z' macros `buffer-beg' and `buffer-z' are.
    (only (schemacs buffer-text)
          *gap-bytes-min*
          new-buffer-text  buffer-text-base  buffer-text-z
          buffer-text-ref code-point->char
          buffer-text-modiff  buffer-text-chars-modiff
          buffer-text-overlay-modiff
          buffer-text-markers set!buffer-text-markers
          buffer-text-beg-unchanged set!buffer-text-beg-unchanged
          %buf-compute-unchanged!
          set!buffer-text-overlay-modiff
          set!buffer-text-modiff  set!buffer-text-chars-modiff)
    ;; The overlays' interval tree - GNU Emacs's `itree.c', which
    ;; `buffer.h:718' includes for `struct buffer''s `overlays' field.
    ;; It is a leaf library, so this import has no cycle.
    (only (schemacs itree)
          make<itree-node> itree-node-init make<itree-iterator>
          itree-node-begin itree-node-end itree-node-data
          set!itree-node-parent set!itree-node-left set!itree-node-right
          itree-node-front-advance itree-node-rear-advance
          itree-node-begin-of itree-node-end-of itree-node-set-region
          itree-create itree-empty-p itree-clear
          itree-insert itree-remove itree-insert-gap itree-delete-gap
          itree-iterator-start itree-iterator-next itree-iterator-narrow
          *ptrdiff-min* *ptrdiff-max*)
    ;; `define-custom` is `custom.el`'s. The one option this library
    ;; declares is `transient-mark-mode`, and it needs the delayed
    ;; initializer and the minor-mode setter; see the declaration for why.
    ;; `custom.scm` imports only the symbol-property leaf, so this is not
    ;; a cycle.
    (only (schemacs custom)
          define-custom custom-initialize-delay custom-set-minor-mode
          custom-variable-p)
    ;; `kill-all-local-variables` keeps a variable that carries the
    ;; `permanent-local` property, which is why `(put ...)` is needed
    ;; here. The leaf holds symbol properties and imports nothing.
    (only (schemacs symbol-props) get)
    (scheme case-lambda))
  (cond-expand
   ;; The record's pretty-printer below is Guile's.
   (guile-3
    (import (only (srfi srfi-9 gnu) set-record-type-printer!))
    )
   (else)
   )
  (export
   *buffer-list*
   *buffer-list-update-hook*
   *current-buffer*
   *uniquify--rename-buffer-advice-function*
   variable-alias set-variable-alias!
   ;; The seams - see the notes on them below. `frame.sld' installs the
   ;; two window ones and the marker library will install the three
   ;; marker ones, each as it loads.
   *current-editor-function*
   *replace-buffer-in-windows-function*
   *build-marker-function*
   *marker-position-function*
   *set-marker-function*
   *set-marker-insertion-type-function* *unchain-buffer-markers-function*
   ;; `CHECK_FIXNUM_COERCE_MARKER` - a position argument that may be a
   ;; marker, and the wrong-buffer check that goes with it
   *check-fixnum-coerce-marker-function*
   *get-text-property-function*
   *get-local-map-function*
   *labeled-restrictions-remove-function*
   *run-hooks-function*
   *make-marker-function*
   *del-range-function*
   *buffer-visited-file-modtime-function*
   ;; The buffer record - `buffer.h`'s struct, which `buffer.c` owns. Its
   ;; accessors are that header's macros: `BUF_PT`, `BUF_BEG`, `BUF_Z`,
   ;; `BUF_MARKERS`, `BVAR (b, ...)`. Everything that reads a buffer goes
   ;; through one of these, and they are exported for that reason.
   allocate-buffer  bufferp  show-text-editor make-indirect-buffer
   text-editor-text  set!text-editor-text
   buffer-pt  set!buffer-pt
   buffer-begv set!buffer-begv buffer-zv set!buffer-zv
   buffer-clip-changed set!buffer-clip-changed
   %text-editor-newline-cache  set!%text-editor-newline-cache
   text-editor-undo-list  set!text-editor-undo-list
   text-editor-save-modiff  set!text-editor-save-modiff
   %buffer-modtime  set!%buffer-modtime
   %buffer-modtime-size  set!%buffer-modtime-size
   %unknown-modtime-nsecs  %nonexistent-modtime-nsecs
   text-editor-cache-long-scans  set!text-editor-cache-long-scans
   ;; `text-editor-deactivate-mark' and its setter are gone: `deactivate-mark'
   ;; is a buffer-local *variable* (`keyboard.c:14030'), keyed by the symbol,
   ;; and read and written through `buffer-local-value' /
   ;; `set-buffer-local-value!' - see the note where the field used to be.
   %mark-marker  set!%mark-marker
   buffer-markers  set!buffer-markers
   text-editor-read-only-flag  set!text-editor-read-only-flag
   text-editor-buffer-name  set!text-editor-buffer-name
   text-editor-file-name  set!text-editor-file-name
   buffer-beg  buffer-z
   ;; `FETCH_CHAR` (`buffer.h`), which has no Lisp name - see the note
   ;; where it is defined. It came here from `engine.scm` 2026-10-13.
   fetch-char
   ;; `SET_PT` (`buffer.h:170`), the write to the point slot, clipped as
   ;; `Fgoto_char` (`editfns.c:233`) clips - see the note where it is
   ;; defined. `goto-char` is the Lisp door onto it; this is the write
   ;; below, and every caller names its buffer. It came here from
   ;; `engine.scm` 2026-10-13, where it was `text-editor-set-cursor`.
   set-point
   ;; `buffer-modified-p' and `buffer-read-only' answer with these: GNU
   ;; Emacs's `buffer-modified-tick', `buffer-modified-p' - which is the
   ;; comparison `SAVE_MODIFF < MODIFF' and not a flag - and the
   ;; `buffer-read-only' variable.
   buffer-modified-tick  buffer-chars-modified-tick
   ;; `BUF_OVERLAY_MODIFF` (`buffer.h`), which Emacs has no Lisp function
   ;; for: `window_outdated` (`window.c:231`) is its only reader.
   buffer-overlay-modified-tick
   buffer-modified-p  set-buffer-modified-p
   *inhibit-modification-hooks*
   *lock-file-function* *unlock-file-function*
   buffer-read-only?  set!buffer-read-only  barf-if-buffer-read-only
   validate-region
   %text-editor-incr-modiff!
   *kill-buffer-query-functions*
   *kill-buffer-hook*
   ;; **The mechanism, under a name of this tree's own.** GNU Emacs's
   ;; `kill-buffer` (`buffer.c:1890') is one function: the command, with
   ;; the interactive spec, and it asks `kill-buffer--possibly-save`
   ;; (`simple.el:11568') when the buffer is modified. The asking needs
   ;; the minibuffer, which is *above* this library, so the two halves are
   ;; two functions here - the command is `files.scm`'s and keeps Emacs's
   ;; name, and this is the half that kills. It was exported *as*
   ;; `kill-buffer` until 2026-10-14, which is a name two libraries
   ;; exported with two different bindings: the environment built for
   ;; `M-:`, the REPL and the init file picked whichever came first, so
   ;; `M-x kill-buffer` there was not the command.
   *scratch-buffer-name*
   *other-buffer-scratch-function*
   buffer-default-directory
   default-directory
   *change-major-mode-hook*
   *inhibit-read-only*
   ;; the whole list, which the redisplay asks before it takes its
   ;; no-properties shortcut. `buffer-overlays' is this tree's helper;
   ;; `overlay-lists' is Emacs's DEFUN of the same information.
   buffer-has-overlays?  buffer-overlays  overlay-lists  overlay-recenter
   delete-all-overlays
   delete-overlay
   copy-overlay
   remove-overlays
   make-overlay
   move-overlay
   next-overlay-change
   overlay-buffer
   overlay-front-advance overlay-rear-advance
   overlay-end
   overlay-get *overlay-property-alias-function*
   overlay-properties
   overlay-priority
   overlay-put
   overlay-start
   overlayp
   overlays-at
   overlays-in
   previous-overlay-change
   ;; `buffer.c`'s two, which `insdel.c' calls on every insertion and
   ;; deletion: they are the tree's `itree_insert_gap'/'itree_delete_gap'
   ;; over the current buffer's overlays, and the evaporate rule.
   adjust-overlays-for-insert
   adjust-overlays-for-delete
   kill-all-local-variables
   major-mode
   mode-name
   set!major-mode
   set!mode-name
   buffer-file-name
   buffer-list
   buffer-list-alist
   buffer-live-p
   buffer-base-buffer
   buffer-local-keymap
   current-local-map
   use-local-map
   buffer-local-value buffer-local-variables
   ;; `cache-long-scans' (`buffer.c:5786'), the buffer-local the
   ;; line-break cache hangs on
   cache-long-scans  set!cache-long-scans
   buffer-truncate-lines
   buffer-word-wrap
   buffer-modified-p
   erase-buffer
   *transient-mark-mode*
   buffer-cursor-in-non-selected-windows
   buffer-cursor-type
   buffer-name
   mark-active set!mark-active transient-mark-mode-value
   set!buffer-cursor-in-non-selected-windows
   set!buffer-cursor-type
   set!buffer-truncate-lines
   set!buffer-word-wrap
   buffer-auto-hscroll-mode
   set!buffer-auto-hscroll-mode
   buffer-overwrite-mode
   set!buffer-overwrite-mode
   buffer-fill-column
   set!buffer-fill-column
   buffer-left-margin
   set!buffer-left-margin
   buffer-left-margin-width set!buffer-left-margin-width
   buffer-right-margin-width set!buffer-right-margin-width
   buffer-fringes-outside-margins set!buffer-fringes-outside-margins
   buffer-saved-size set!buffer-saved-size
   buffer-auto-fill-function
   set!buffer-auto-fill-function
   buffer-tab-width
   set!buffer-tab-width
   buffer-hscroll-margin
   set!buffer-hscroll-margin
   buffer-hscroll-step
   set!buffer-hscroll-step
   buffer-read-only?
   bufferp
   bury-buffer
   current-buffer
   get-buffer
   *case-fold-search*
   *show-trailing-whitespace*
   find-buffer-visiting
   get-buffer-create
   generate-new-buffer
   generate-new-buffer-name
   %kill-buffer
   other-buffer
   record-buffer!
   rename-buffer
   run-buffer-list-update-hook!
   save-current-buffer
   set-buffer
   set-buffer-local-value!
   kill-local-variable local-variable-p call-with-buffer-local
   hook-value
   set-buffer-modified-p
   restore-buffer-modified-p
   set!buffer-default-directory
   set!buffer-file-name
   set!buffer-local-keymap
   set!buffer-name
   set!buffer-read-only
   with-current-buffer
   )
  (begin
    ;;----------------------------------------------------------------
    ;; The buffers that exist, and the one that is current
    (define *buffer-list*
      ;; GNU Emacs's `Vbuffer-alist': the live buffers, as an association
      ;; list of (NAME . BUFFER) ordered most-recently-used first.
      ;;
      ;; One structure serves three purposes in Emacs and here: it is what
      ;; `GET-BUFFER' searches by name, what `BUFFER-LIST' returns, and
      ;; what the order of `OTHER-BUFFER' and `BURY-BUFFER' means. A hash
      ;; table keyed by name would find a buffer faster and lose the order,
      ;; which is why Emacs does not use one.
      ;;
      ;; It is a parameter rather than a module-level variable so that a
      ;; test can bind it, which is this project's convention for state
      ;; that a test would otherwise leak into the next one.
      ;;--------------------------------------------------------------
      (make-parameter '()))
    (define *buffer-list-update-hook*
      ;; GNU Emacs's `buffer-list-update-hook': thunks run whenever the
      ;; list changes - a buffer made, killed, or moved in the order.
      ;; Emacs runs it from `Fset_buffer_list'; so does this.
      ;;--------------------------------------------------------------
      (make-parameter '()))
    (define *case-fold-search*
      ;; GNU Emacs's `case-fold-search' (buffer.c:6009): "Non-nil if
      ;; a case-insensitive search should be done." A nil value makes
      ;; every search and every case-sensitive-predicate case
      ;; sensitive; t makes them insensitive. It is buffer-local in
      ;; Emacs; the buffer-local machinery is this tree's parameters
      ;; until the value is the buffer's - which is what the other
      ;; defvars here are too.
      ;;--------------------------------------------------------------
      (make-parameter #t))
    (define *kill-buffer-query-functions*
      ;; GNU Emacs's `kill-buffer-query-functions': procedures of no
      ;; arguments asked before a buffer is killed, in order. A false
      ;; answer from any of them cancels the kill. This is where "Buffer
      ;; modified; kill anyway?" belongs.
      ;;--------------------------------------------------------------
      (make-parameter '()))
    (define *kill-buffer-hook*
      ;; GNU Emacs's `kill-buffer-hook' (`buffer.c:4953'): "Hook to be
      ;; run before a buffer is killed."
      ;;
      ;; `run_hook (Qkill_buffer_hook)` is `buffer.c:1999' - after the
      ;; query functions, before the buffer leaves the windows. The
      ;; *buffer-local* half of the hook is not carried (`add-hook`'s
      ;; LOCAL argument needs a hook to be a buffer-local variable), so
      ;; there is one global list, and a function that wants to act on
      ;; one buffer's state guards itself - which is what
      ;; `occur--garbage-collect-revert-args`'s entry does.
      ;;--------------------------------------------------------------
      (make-parameter '()))
    (define *scratch-buffer-name* "*scratch*")
    ;; ^ The name of the buffer Emacs makes when there would otherwise be
    ;; no buffer at all, and the name it starts with.
    (define *other-buffer-scratch-function* (make-parameter #f))
    ;; ^ `other-buffer`'s fallback when there is no other buffer.
    ;; GNU Emacs's `Fother_buffer` calls the *Lisp* function
    ;; `get-scratch-buffer-create` there (`buffer.c`: "If no other buffer
    ;; exists, return the buffer `*scratch*' (creating it if necessary)")
    ;; - which is `simple.el`'s, above this library. The seam is the
    ;; obarray's stand-in: `window.scm` installs a thunk that consults
    ;; `*get-scratch-buffer-create-function*`, and `startup.scm` supplies
    ;; the real function when it loads. Until then a bare `*scratch*` is
    ;; made, which is what Emacs's own C would do with nothing to call.
    (define (run-buffer-list-update-hook!)
      ;; Tell whoever is listening that the list of buffers changed.
      ;;--------------------------------------------------------------
      (for-each (lambda (thunk) (thunk)) (*buffer-list-update-hook*)))
    (define (buffer-list-alist)
      ;; The list itself, names and buffers: GNU Emacs's `Vbuffer-alist'
      ;; as a value. `BUFFER-LIST' is the same list without the names.
      ;;--------------------------------------------------------------
      (*buffer-list*))
    (define (buffer-list)
      ;; Every live buffer, most-recently-used first: GNU Emacs's
      ;; `(buffer-list)'. What "most recently used" means to Emacs is the
      ;; order of the list itself, which the functions below maintain: a
      ;; new buffer goes to the front, `BURY-BUFFER' sends one to the end,
      ;; and the display code promotes a buffer to the front when it shows
      ;; it (that last one is not wired here yet - see `RECORD-BUFFER!'
      ;; below).
      ;;--------------------------------------------------------------
      (map cdr (*buffer-list*)))
    (define (buffer-live-p thing)
      ;; Whether THING is a buffer that still exists: GNU Emacs's
      ;; `buffer-live-p' (`buffer.c:...'), whose whole test is
      ;; `BUFFERP (object) && BUFFER_LIVE_P (XBUFFER (object))' and
      ;; whose `BUFFER_LIVE_P (b)' is `!NILP (BVAR (b, name))' - "a
      ;; buffer is live while it has a name". Killing one clears the
      ;; name (`%kill-buffer', the C's `bset_name (b, Qnil)').
      ;;
      ;; **It was a walk of `*buffer-list*'**, which is a different set:
      ;; a buffer made by `allocate-buffer' (the C's
      ;; `allocate_buffer') is live and named and is not in the list
      ;; until something puts it there. `set-window-configuration` asks
      ;; this of exactly such a buffer - one a frame was built over - and
      ;; answered no, so every restore took the "buffer is dead" branch
      ;; and threw the window's saved buffer away.
      ;;--------------------------------------------------------------
      (and (bufferp thing)
           (and (buffer-name thing) #t)))
    (define (buffer-base-buffer . args)
      ;; GNU Emacs's `buffer-base-buffer' (`buffer.c:1342'): "Return the
      ;; base buffer of indirect buffer BUFFER. If BUFFER is not
      ;; indirect, return nil. BUFFER defaults to the current buffer."
      ;;--------------------------------------------------------------
      (let ((buffer (if (pair? args) (car args) (current-buffer))))
        (unless (bufferp buffer)
          (error "Wrong type argument: bufferp, ~s" buffer))
        (%buffer-base-buffer buffer)))

    (define (make-indirect-buffer base-buffer name . args)
      ;; GNU Emacs's `make-indirect-buffer' (`buffer.c:807'): "Create and
      ;; return an indirect buffer for buffer BASE-BUFFER, named NAME."
      ;; "Optional argument CLONE non-nil means preserve BASE-BUFFER's
      ;; state, such as major and minor modes, in the indirect buffer."
      ;;
      ;; An indirect buffer *shares the text* - the `buffer-text', and
      ;; with it the marker chain and the interval tree, because both
      ;; live on `struct buffer_text' - and keeps its own point, its own
      ;; narrowing, its own overlays, its own buffer-locals and its own
      ;; name. Point, BEGV and ZV are recorded in markers (made here the
      ;; first time any indirect buffer exists, for the base as well as
      ;; the new buffer) so that an edit through either buffer moves the
      ;; other's point.
      ;;--------------------------------------------------------------
      (let* ((clone (if (pair? args) (car args) #f))
             (inhibit-hooks (if (and (pair? args) (pair? (cdr args)))
                                (cadr args)
                                #f))
             (base (cond ((bufferp base-buffer) base-buffer)
                         ((string? base-buffer) (get-buffer base-buffer))
                         (else #f))))
        (unless base
          (error "No such buffer: `~a'" base-buffer))
        (unless (buffer-live-p base)
          (error "Base buffer has been killed"))
        (unless (string? name)
          (error "Wrong type argument: stringp, ~s" name))
        (when (string=? name "")
          (error "Empty string for buffer name is not allowed"))
        (when (get-buffer name)
          (error "Buffer name `~a' is in use" name))
        ;; "No double indirection - if base buffer is indirect, new
        ;; buffer becomes an indirect to base's base" (`buffer.c:857').
        (let* ((root (or (%buffer-base-buffer base) base))
               (new (allocate-buffer)))
          ;; "Use the base buffer's text object."
          (set!text-editor-text new (text-editor-text root))
          (set!%buffer-base-buffer new root)
          (set!%buffer-pt new (%buffer-pt root))
          (set!%buffer-begv new (%buffer-begv root))
          (set!%buffer-zv new (%buffer-zv root))
          ;; "An indirect buffer shares undo list of its base."
          (set!text-editor-undo-list new (text-editor-undo-list root))
          (set!text-editor-buffer-name new (string-copy name))
          (when inhibit-hooks
            (set-buffer-local-value! new 'inhibit-buffer-hooks #t))
          (parameterize ((*buffer-list-update-hook*
                          (if inhibit-hooks '() (*buffer-list-update-hook*))))
            (register-buffer! new name))
          ;; "Make sure the base buffer has markers for its narrowing."
          (unless (%buffer-pt-marker root)
            (set!%buffer-pt-marker root
                                   ((*build-marker-function*) root (%buffer-pt root)))
            (set!%buffer-begv-marker root
                                     ((*build-marker-function*) root (%buffer-begv root)))
            (set!%buffer-zv-marker root
                                   ((*build-marker-function*) root (%buffer-zv root)))
            ((*set-marker-insertion-type-function*)
             (%buffer-zv-marker root) #t))
          (if clone
              ;; `clone-per-buffer-values' copies the buffer-local half;
              ;; the file name and the minor modes are cleared, as the C
              ;; clears them, and the mode change hook is what installs
              ;; the mode for real.
              (begin
                (let ((slots (hashq-ref buffer-slots-table root '())))
                  (hashq-set! buffer-slots-table new
                              (map (lambda (cell) (cons (car cell) (cdr cell)))
                                   slots)))
                ;; `clone_per_buffer_values` copies the per-buffer
                ;; fields as well: the `local_flags` (`buffer.h`) with
                ;; them, so the read-only flag travels, and a marker
                ;; field is rebuilt for the clone rather than shared
                ;; (`buffer.c:740'').
                (set!text-editor-read-only-flag
                 new (text-editor-read-only-flag root))
                (let ((root-mark (%mark-marker root)))
                  (let ((pos (and root-mark
                                  ((*marker-position-function*) root-mark))))
                    (set!%mark-marker
                     new
                     (if pos
                         ((*build-marker-function*) new pos)
                         ((*make-marker-function*))))))
                ;; `clone_per_buffer_values`' "copy_overlays (from, to)"
                ;; (`buffer.c`, at the end): each overlay is a new object
                ;; in the clone with the same ends, advance flags and
                ;; properties. Emacs's `build_overlay`/`Fmake_overlay`
                ;; is what makes it; the copy is independent, so moving
                ;; or deleting one in either buffer leaves the other.
                (%copy-overlays root new)
                (set!text-editor-file-name new #f)
                (let ((reader (and (custom-variable-p 'clone-indirect-buffer-hook)
                                   (get 'clone-indirect-buffer-hook 'custom-reader))))
                  (when reader
                    (let ((hook (reader)))
                      (when (pair? hook)
                        (parameterize ((*current-buffer* new))
                          (for-each (lambda (f) (f)) hook)))))))
              ;; "Give the indirect buffer markers for its narrowing."
              (begin
                (set!%buffer-pt-marker new
                                       ((*build-marker-function*) new (%buffer-pt new)))
                (set!%buffer-begv-marker new
                                         ((*build-marker-function*) new (%buffer-begv new)))
                (set!%buffer-zv-marker new
                                       ((*build-marker-function*) new (%buffer-zv new)))
                ((*set-marker-insertion-type-function*)
                 (%buffer-zv-marker new) #t)))
          (unless inhibit-hooks
            (run-buffer-list-update-hook!))
          new)))
    ;;----------------------------------------------------------------
    ;; The current buffer, and the two seams to the window code
    ;;------------------------------------------------------------------
    (define *current-buffer* (make-parameter #f))
    ;; ^ The buffer commands act on: GNU Emacs's `current_buffer', the C
    ;; global that `set-buffer' writes and that the *window code* writes
    ;; too. False means "no choice has been made", and `CURRENT-BUFFER'
    ;; answers the window's for it.
    ;;
    ;; **It is defined here, and it used to be defined in `frame.sld'.**
    ;; Emacs declares it in `buffer.c' and `Fselect_window' writes it -
    ;;
    ;;   Fset_buffer (w->contents);   /* `window.c:534' */
    ;;
    ;; - so both libraries have to reach it, and a Scheme import cannot be
    ;; circular. It sat with the frame state because the frame is the
    ;; lower library *today*; it is here now because this library defines
    ;; the buffer record, so the frame's window code is the one built on
    ;; it. `frame.sld' imports it and re-exports it, so every library that
    ;; asks the frame for it still finds it, and `select-window' still
    ;; writes it.
    (define *current-editor-function*
      ;; How the window's buffer is found when no choice has been made:
      ;; the half of `current_buffer' that the *window code* maintains.
      ;; `frame.sld' installs its `current-editor' here as it loads.
      ;;
      ;; A seam and not a call, for the reason above: this library cannot
      ;; import `frame.sld', which is built on it. It is the arrangement
      ;; `*read-buffer-to-switch*' (`window.sld') and
      ;; `*text-property-offset-function*' already use.
      ;;--------------------------------------------------------------
      (make-parameter (lambda () #f)))
    (define *replace-buffer-in-windows-function*
      ;; GNU Emacs's `replace_buffer_in_windows' (`window.c:3722'), which
      ;; `Fkill_buffer' calls (`buffer.c:2032') to put another buffer into
      ;; every window that was showing the one being killed. It is the
      ;; window code's function, so it arrives through this seam, which
      ;; `frame.sld' installs.
      ;;--------------------------------------------------------------
      (make-parameter (lambda (buffer) #f)))
    ;; `marker.scm`'s operations the buffer's own mark needs.
    ;; `allocate_buffer` makes that mark with the constructor
    ;; (`buffer.c:672`). `marker.scm` is built on *this* library - a
    ;; marker is added to a buffer's chain, and that chain is a field of
    ;; the record below - so it cannot be imported here, and these arrive
    ;; the way the two above do.
    ;;
    ;; An overlay's ends are *not* markers, and have not been since the
    ;; overlay rewrite: they are an `itree_node`'s begin and end (see the
    ;; Overlays section), so none of this is needed by `make-overlay`.
    ;;
    ;; The shapes are Emacs's own: `build-marker` takes the buffer and a
    ;; position because that is what the C passes when it has a buffer in
    ;; hand (`alloc.c:3801`), and `set-marker` takes one because its
    ;; BUFFER argument is what says which buffer a marker is being put
    ;; into (`marker.c:607`).
    (define *make-marker-function*      (make-parameter (lambda args #f)))
    (define *build-marker-function*     (make-parameter (lambda args #f)))
    (define *marker-position-function*  (make-parameter (lambda (marker) #f)))
    (define *check-fixnum-coerce-marker-function*
      ;; `CHECK_FIXNUM_COERCE_MARKER` (`buffer.h`): a position argument
      ;; that may be a marker. MARKER's position is the answer, and a
      ;; marker in the wrong buffer - or in no buffer at all - is the
      ;; C's `signal_error ("Marker points into wrong buffer", m)`.
      ;; Installed by `marker.scm`; the default passes the value through,
      ;; which is right for every non-marker.
      (make-parameter (lambda (value buffer) value)))
    (define *set-marker-function*       (make-parameter (lambda args #f)))
    (define *unchain-buffer-markers-function*
      ;; GNU Emacs's kill-time marker unchain (`buffer.c:2135`), which
      ;; lives in marker.c; installed by `marker.scm`.
      (make-parameter (lambda (buffer) #f)))
    (define *set-marker-insertion-type-function*
      (make-parameter (lambda args #f)))
    (define *get-text-property-function*
      ;; GNU Emacs's `get-text-property', which `barf-if-buffer-read-only`
      ;; below asks about the `inhibit-read-only` property. The interval
      ;; tree's lookups are `intervals.scm`'s and that library is above
      ;; this one, so the call arrives through a seam - and a cold one:
      ;; the read-only test only reaches it when the buffer is read-only
      ;; *and* `inhibit-read-only' is nil. `textprop.scm` installs it.
      ;;--------------------------------------------------------------
      (make-parameter #f))
    (define *get-local-map-function*
      ;; GNU Emacs's `get_local_map` (`intervals.c:2176`), which
      ;; `current_active_maps` (`keymap.c`) calls to read a buffer's
      ;; `local-map`/`keymap` *text properties* at a click's position.
      ;; The function is `editfns.scm`'s, one library above this one, so
      ;; the call arrives through a seam; a click with no buffer position
      ;; (a mode line, a tab) never reaches it, and a key pressed at the
      ;; keyboard does not either. `editfns.scm` installs it.
      ;;--------------------------------------------------------------
      (make-parameter (lambda (position buffer type) #f)))
    (define *labeled-restrictions-remove-function*
      ;; GNU Emacs's `labeled_restrictions_remove_in_current_buffer`
      ;; (`editfns.c:2808'), which `Ferase_buffer` calls before it
      ;; widens (`buffer.c:2490`): a labeled restriction's markers would
      ;; otherwise outlive the text they bound. The stack is
      ;; `editfns.scm`'s and that library is above this one, so the call
      ;; comes through a seam; `editfns.scm` installs it at load, and
      ;; the default does nothing - a session that never loads `editfns`
      ;; has no labeled restrictions to drop either.
      ;;--------------------------------------------------------------
      (make-parameter (lambda (buffer) #f)))
    (define *del-range-function*
      ;; GNU Emacs's `del_range' (`insdel.c`), which is what
      ;; `Ferase_buffer' calls to empty a buffer (`buffer.c:2472'). It is
      ;; `insdel.c`'s and insdel.c sits ABOVE this library - the whole
      ;; point of the split - so the one call this library makes back into
      ;; it arrives through a seam.
      ;;
      ;; It takes two positions, one-based, and deletes between them.
      ;;--------------------------------------------------------------
      (make-parameter (lambda (from to) #f)))
    (define *run-hooks-function*
      ;; How a hook is run from this library. `run-hooks' is `subr.el''s,
      ;; and only `kill-all-local-variables' below wants it - the one line
      ;; of this library that runs `change-major-mode-hook'.
      ;;
      ;; **Why it is a seam and not an import.** `(schemacs subr)'
      ;; reaches the engine the long way round - `subr.sld' imports
      ;; `fns.sld', which imports `intervals.sld', which imports the
      ;; engine - so importing `subr' here makes this library depend on
      ;; the engine, and the engine has to be built on *this* library,
      ;; because the buffer record is here. That is the cycle this seam
      ;; cuts, and it is the reason the record could not move here
      ;; before. `subr.sld' installs its `run-hooks' as it loads, which
      ;; is after this library once the record is here.
      ;;
      ;; **Transient.** Until the record does move, the engine is still
      ;; below this library, so `subr.sld' still loads *before* it and
      ;; cannot install this - `frame.sld' stands in, as it does for the
      ;; three marker seams above, and for the same reason.
      ;;--------------------------------------------------------------
      (make-parameter (lambda (hooks) #f)))
    (define *buffer-visited-file-modtime-function*
      ;; GNU Emacs's `buffer_visited_file_modtime' (`fileio.c:6157'),
      ;; which `record_first_change' (`undo.c:210') calls to write the
      ;; visited file's modification time into the `(t . TIME)' mark of
      ;; the last save.
      ;;
      ;; **Why it is a seam and not an import.** It is declared here, on
      ;; the record it reads `modtime' and `modtime_size' from, because
      ;; both libraries that need it are above this one and `fileio.scm'
      ;; cannot import the engine: fileio.c is up where files are, and
      ;; the engine is insdel.c and does not know what a file is. The
      ;; engine reads this; `fileio.scm' installs it as it loads.
      ;;
      ;; The default answers 0, "no time is known", and that is not a
      ;; placeholder: it is what `buffer_visited_file_modtime' answers
      ;; for a buffer whose `modtime' is `UNKNOWN_MODTIME_NSECS', which
      ;; is every buffer that visits no file - so a unit test that loads
      ;; the engine alone records `(t . 0)', which is Emacs's own answer
      ;; there.
      ;;--------------------------------------------------------------
      (make-parameter (lambda (buffer) 0)))
    (define (current-buffer)
      ;; The buffer a command acts on: GNU Emacs's `(current-buffer)'.
      ;;
      ;; The answer is the dynamically current buffer when `SET-BUFFER'
      ;; has set one, and otherwise whatever the frame makes current -
      ;; the echo area's buffer while a minibuffer is read, else the
      ;; selected window's. Emacs has the same order with the parts in
      ;; different places: `current_buffer' is written by `set-buffer' and
      ;; by the window code.
      ;;--------------------------------------------------------------
      (or (*current-buffer*) ((*current-editor-function*))))
    (define (set-buffer buffer)
      ;; Make BUFFER the current buffer: GNU Emacs's `set-buffer'. It does
      ;; *not* put the buffer in a window - "if you want to change which
      ;; buffer is displayed in the selected window, use
      ;; `switch-to-buffer'" - and it does not reorder the list.
      ;;
      ;; **Setting it to the buffer that is *already* current does
      ;; nothing**, which is `set_buffer_internal_1`'s first two lines
      ;; (`buffer.c:2327`):
      ;;
      ;;     if (current_buffer == b)
      ;;       return;
      ;;
      ;; That early return is load-bearing here in a way it is not in the
      ;; C, because this tree's current buffer has *two* levels and Emacs
      ;; has one: `*current-buffer*` is #f when no choice has been made
      ;; and the frame's window answers instead, and a buffer is put there
      ;; only when `set-buffer` really means to change it. Writing the
      ;; buffer that is current anyway would turn "ask the frame" into
      ;; "this buffer, pinned", and it would stay pinned for the rest of
      ;; the session - every later command acting on it while the screen
      ;; showed another, `C-x b` and `C-x o` looking like they did
      ;; nothing.
      ;;
      ;; It showed up three functions away, in `save-excursion`: the C's
      ;; `save_excursion_restore` is `Fset_buffer` and this port's is
      ;; `set-buffer`, so *any* `save-excursion` used to pin - which is
      ;; every function in `simple.el` that wraps a body in one. The C
      ;; has the same line and gets away with it because a no-op there is
      ;; a no-op; the pinning was this tree's alone.
      ;;--------------------------------------------------------------
      (define (buffer-or-name thing)
        (cond ((bufferp thing) thing)
              ((string? thing) (get-buffer thing))
              (else #f)))
      (let ((buffer (buffer-or-name buffer)))
        (unless buffer
          (error "No such buffer" buffer))
        (unless (eq? buffer (current-buffer))
          (let ((old (current-buffer)))
            (when old (%record-buffer-state old)))
          (*current-buffer* buffer)
          (%fetch-buffer-state buffer))
        buffer))
    (define (save-current-buffer thunk)
      ;; Call THUNK with the current buffer as it is, and put the current
      ;; buffer back afterwards whatever THUNK does: GNU Emacs's
      ;; `save-current-buffer'. Emacs's is a macro, and re-entrant the same
      ;; way - the restore is a `dynamic-wind' here and an unwind form
      ;; there.
      ;;--------------------------------------------------------------
      (let ((saved (*current-buffer*)))
        (dynamic-wind
          (lambda () #f)
          thunk
          (lambda ()
            ;; The C's restore is `Fset_buffer', so it records and
            ;; fetches markers; assigning the parameter would leave a
            ;; buffer that gained markers unfetched.
            (if saved
                (set-buffer saved)
                (let ((cur (current-buffer)))
                  (when cur (%record-buffer-state cur))
                  (*current-buffer* #f)))))))
    (define-syntax with-current-buffer
      ;; Run the body with BUFFER current, and restore the current buffer
      ;; afterwards: GNU Emacs's `with-current-buffer', which is
      ;; `save-current-buffer' with a `set-buffer' inside.
      ;;
      ;; It is a macro here as it is in Emacs - not a procedure taking a
      ;; thunk - because the body is several forms and the point of it is
      ;; that they read as if the buffer were simply current:
      ;;
      ;;     (with-current-buffer "*Completions*"
      ;;       (erase-buffer)
      ;;       (insert "hello"))
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((with-current-buffer buffer body ...)
         ;; **Host fast path (not in Emacs; DEPARTURES.md, 2026-12-23
         ;; third pass).** When BUFFER is already the current buffer,
         ;; `set-buffer` is a no-op (buffer.c:2327), and the save/restore
         ;; pair would only allocate a closure and dynamics for nothing.
         ;; `render!`, `display-window!` and `update-window!` all wrap
         ;; the window's own buffer on every redisplay, so this common
         ;; case was a fixed allocation per window per
         ;; `with-current-buffer`.
         (let ((target buffer))
           (if (eq? target (current-buffer))
               ;; A `let` body, not `begin`: tests and callers can put
               ;; internal `define`s in a `with-current-buffer` body, and
               ;; `begin` inside an expression forbids them.
               (let ()
                 body ...)
               (save-current-buffer
                (lambda ()
                  (set-buffer target)
                  body ...)))))))
    (define (record-buffer! buffer)
      ;; Move BUFFER to the front of the list, it having just been shown or
      ;; selected: GNU Emacs's `record_buffer' in `window.c'.
      ;;
      ;; This is not called by anything yet. Emacs calls it from the
      ;; display code, which this project's renderer does not know about
      ;; yet, so the order is only what making, killing and burying make
      ;; it. It is here because it is the other half of the order, and
      ;; because `OTHER-BUFFER' is defined in terms of it.
      ;;--------------------------------------------------------------
      (let ((name (buffer-name buffer)))
        (*buffer-list*
         (cons (cons name buffer)
               (let loop ((rest (*buffer-list*)))
                 (cond ((null? rest) '())
                       ((eq? (cdar rest) buffer) (loop (cdr rest)))
                       (else (cons (car rest) (loop (cdr rest))))))))
        (run-buffer-list-update-hook!)
        buffer))
    ;;----------------------------------------------------------------
    ;; Names
    (define *show-trailing-whitespace*
      ;; GNU Emacs's `show-trailing-whitespace' (xdisp.c:38640, a
      ;; DEFVAR buffer-local): "Non-nil means highlight trailing
      ;; whitespace. The face used for trailing whitespace is
      ;; `trailing-whitespace'." The highlighting itself is the
      ;; redisplay's, which does not port yet; what is read so far is
      ;; `kill-line''s question - whether trailing whitespace counts
      ;; as visible text - which is why it exists. Nil, as the C's
      ;; default is. Buffer-local in Emacs; the buffer-local spelling
      ;; here is a parameter until the store is per-buffer.
      ;;--------------------------------------------------------------
      (make-parameter #f))
    (define-custom *transient-mark-mode* #t
      "Non-nil if Transient Mark mode is enabled.
See the command `transient-mark-mode' for a description of this minor mode.

Non-nil also enables highlighting of the region whenever the mark is active.
The region is highlighted with the `region' face.
The variable `highlight-nonselected-windows' controls whether to highlight
all windows or just the selected window.

Lisp programs may give this variable certain special values:

- The symbol `lambda' enables Transient Mark mode temporarily.
  The mode is disabled again after any subsequent action that would
  normally deactivate the mark (e.g. buffer modification).

- The pair (only . OLDVAL) enables Transient Mark mode
  temporarily.  After any subsequent point motion command that is
  not shift-translated, or any other action that would normally
  deactivate the mark (e.g. buffer modification), the value of
  `transient-mark-mode' is set to OLDVAL."
      ;; GNU Emacs's `transient-mark-mode' is `buffer.c`'s DEFVAR_LISP,
      ;; and it is a *user option* because `cus-start.el:165` says so:
      ;;
      ;;   (transient-mark-mode editing-basics boolean nil
      ;;     :standard (not noninteractive)
      ;;     :initialize custom-initialize-delay
      ;;     :set custom-set-minor-mode)
      ;;
      ;; **`(not noninteractive)` is written as the standard**, because
      ;; there is no batch mode here to differ from and the expression
      ;; would be a constant: `noninteractive` is `#f` in every session.
      ;; That default is why an interactive Emacs has the mode on though
      ;; the C's own value is nil, and why `emacs --batch -Q` answers nil.
      ;;
      ;; **`:initialize custom-initialize-delay` is load-bearing.** The
      ;; `:set` is `custom-set-minor-mode`, which runs the mode's
      ;; *command* - and that command is `simple.el`'s, defined long after
      ;; this library. The declaration therefore only queues the symbol;
      ;; `command-line` processes the queue once every library is loaded
      ;; and before the init file, which is Emacs's own order
      ;; (`startup.el:1479`), and is what runs the mode at startup the way
      ;; a dumped Emacs does.
      :type 'boolean
      :group 'editing-basics
      :initialize custom-initialize-delay
      :set custom-set-minor-mode)
    (define (transient-mark-mode-value)
      ;; The mode as the *buffer* sees it: its own value if it has one,
      ;; else the global one. GNU Emacs turns the mode on for a single
      ;; command by setting the buffer-local value to the symbol `lambda'
      ;; (`activate-mark`) or to `(only . OLDVAL)` (shift selection), and
      ;; `deactivate-mark`/`mouse-set-region-1` put it back - the cases
      ;; where the buffer and the global differ.
      ;;
      ;; **The parameter `*transient-mark-mode*` is the *value*; this is
      ;; the buffer's view of it**, and it takes the `-value` suffix
      ;; because the command of the same name is `simple.el`'s and this
      ;; is a Lisp-1. That is the family `electric-indent-mode-value` and
      ;; `electric-pair-mode-value` belong to - the same reader, for the
      ;; same reason. (`define-minor-mode`'s generated reader is
      ;; `MODE-variable`, the *storage* accessor; this is the
      ;; buffer-or-global one.)
      ;;--------------------------------------------------------------
      (buffer-local-value (current-buffer) 'transient-mark-mode
                          (*transient-mark-mode*)))
    (define (buffer-cursor-type buffer)
      ;; The cursor BUFFER wants: GNU Emacs's `cursor-type', which
      ;; `buffer.c' declares as a per-buffer variable (so a buffer can
      ;; turn its cursor off, or ask for a bar, without touching any
      ;; other buffer). Emacs reads it as `BVAR (buf, cursor_type)' from
      ;; `get_window_cursor_type', and the values are the ones its
      ;; docstring lists:
      ;;
      ;;   t               use the cursor specified for the frame
      ;;   nil             don't display a cursor
      ;;   box             a filled box cursor
      ;;   hollow          a hollow box cursor
      ;;   bar             a vertical bar cursor, default width
      ;;   (bar . WIDTH)   a vertical bar cursor of WIDTH
      ;;   hbar            a horizontal bar cursor, default height
      ;;   (hbar . HEIGHT) a horizontal bar cursor of HEIGHT
      ;;   anything else   a hollow box cursor
      ;;
      ;; `(schemacs xdisp)' is what interprets them
      ;; (`get-specified-cursor-type'), as in Emacs.
      ;;--------------------------------------------------------------
      (buffer-local-value buffer 'cursor-type #t))
    (define (set!buffer-cursor-type buffer value)
      (set-buffer-local-value! buffer 'cursor-type value))
    (define (cache-long-scans . args)
      ;; GNU Emacs's `cache-long-scans' (`buffer.c:5786'): "Non-nil means
      ;; that Emacs should use caches in attempt to speedup buffer
      ;; scans." A per-buffer variable, true by default, and the switch
      ;; the line-break cache hangs on - `find_newline' consults it
      ;; before making one (`search.c:618'). It is read through the
      ;; engine, because that is where it is consulted and the engine is
      ;; below this library.
      ;;--------------------------------------------------------------
      (let ((buffer (if (pair? args) (car args) (current-buffer))))
        (text-editor-cache-long-scans buffer)))
    (define (set!cache-long-scans buffer value)
      ;; Emacs's `setq-local' of it; the engine's setter is the same one
      ;; the buffer's own field uses.
      ;;--------------------------------------------------------------
      (set!text-editor-cache-long-scans buffer value))
    (define (buffer-truncate-lines buffer)
      ;; Whether BUFFER's long lines are cut off at the window edge
      ;; instead of continuing onto the next screen row: GNU Emacs's
      ;; `truncate-lines', which `buffer.c' declares as a per-buffer
      ;; variable and which is nil by default - so a long line *wraps*,
      ;; and `\' is what a continued row ends with.
      ;;
      ;; The full rule is `init_iterator' (`xdisp.c'), and
      ;; `truncate-partial-width-windows' overrides it for a window that
      ;; is not the full width of the frame:
      ;;
      ;;   | Non-nil means do not display continuation lines.  Instead,
      ;;   | give each line of text just one screen line.
      ;;
      ;; A minibuffer sets it to nil, and `visual-line-mode' wants it nil
      ;; too (it sets `word-wrap' instead).
      ;;--------------------------------------------------------------
      (buffer-local-value buffer 'truncate-lines #f))
    (define (set!buffer-truncate-lines buffer value)
      (set-buffer-local-value! buffer 'truncate-lines value))
    (define (buffer-word-wrap buffer)
      ;; Whether BUFFER's continuation lines break at a space near the
      ;; window's right edge rather than at the edge itself: GNU Emacs's
      ;; `word-wrap', another of `buffer.c''s, nil by default.
      ;;
      ;;   | When word-wrapping is on, continuation lines are wrapped at
      ;;   | the space or tab character nearest to the right window edge.
      ;;   | If nil, continuation lines are wrapped at the right screen
      ;;   | edge.
      ;;
      ;; It has no effect while lines are truncated, and
      ;; `visual-line-mode' is what usually turns it on.
      ;;--------------------------------------------------------------
      (buffer-local-value buffer 'word-wrap #f))
    (define (set!buffer-word-wrap buffer value)
      (set-buffer-local-value! buffer 'word-wrap value))
    (define (buffer-auto-hscroll-mode buffer)
      ;; Whether a window whose point leaves the window's horizontal view
      ;; scrolls itself just enough to bring it back: GNU Emacs's
      ;; `auto-hscroll-mode', which `xdisp.c' declares as a buffer-local
      ;; DEFVAR_LISP and which is t by default - so by default Emacs
      ;; hscrolls automatically. The value `current-line' means only the
      ;; line point is on is scrolled (`hscrolling_current_line_p'), and
      ;; that mode is not ported: `hscroll-window!' acts for the whole
      ;; window whatever the value, and only nil turns the machinery off.
      ;;--------------------------------------------------------------
      (buffer-local-value buffer 'auto-hscroll-mode #t))
    (define (set!buffer-auto-hscroll-mode buffer value)
      (set-buffer-local-value! buffer 'auto-hscroll-mode value))
          (define (buffer-tab-width buffer)
      ;; How wide a tab is in columns: GNU Emacs's `tab-width', a
      ;; buffer-local DEFVAR_PER_BUFFER whose default is 8
      ;; (`buffer.c:4880'), which `indent-to' and the display both read.
      ;;--------------------------------------------------------------
      (buffer-local-value buffer 'tab-width 8))
          (define (set!buffer-tab-width buffer value)
      (set-buffer-local-value! buffer 'tab-width value))
          (define (buffer-overwrite-mode buffer)
      ;; Which overwrite mode this buffer is in: GNU Emacs's
      ;; `overwrite-mode', a buffer-local DEFVAR_PER_BUFFER of `cmds.c'
      ;; whose default is nil (`buffer.c:5480' - `DEFVAR_PER_BUFFER
      ;; ("overwrite-mode", overwrite_mode, Qoverwrite_mode, ...)').
      ;;
      ;; It is nil, or one of two symbols - `overwrite-mode-textual' and
      ;; `overwrite-mode-binary' - and the value *is* the mode: there is
      ;; no separate on/off flag, which is why `overwrite-mode' being
      ;; non-nil is the same statement as "overwrite mode is on" and why
      ;; `binary-overwrite-mode' is a second command over one variable
      ;; rather than a second mode.
      ;;
      ;; `internal-self-insert' reads it on every character typed, and
      ;; the mode line reads it for the ` Ovwrt' lighter.
      ;;--------------------------------------------------------------
      (buffer-local-value buffer 'overwrite-mode #f))
    (define (set!buffer-overwrite-mode buffer value)
      (set-buffer-local-value! buffer 'overwrite-mode value))
    (define (buffer-fill-column buffer)
      ;; The column `fill-paragraph' and auto fill fill to: GNU Emacs's
      ;; `fill-column', a buffer-local DEFVAR_PER_BUFFER whose default
      ;; is 70 (`buffer.c:4898').
      ;;--------------------------------------------------------------
      (buffer-local-value buffer 'fill-column 70))
    (define (set!buffer-fill-column buffer value)
      (set-buffer-local-value! buffer 'fill-column value))
    (define (buffer-saved-size buffer)
      ;; GNU Emacs's `buffer-saved-size` (`buffer.c:4910`), the Lisp face
      ;; of `struct buffer`'s `save_length`: "Length of the buffer when it
      ;; was last saved, or -1 if unknown." -1 is Emacs's initial value,
      ;; which `which-function-mode`'s MAXOUT test compares against.
      ;;
      ;; **This tree's save path does not write it yet** - the reader is
      ;; carried because `which-func` asks; a save leaves -1, so the
      ;; MAXOUT test always lets the index be built. A named departure.
      ;;--------------------------------------------------------------
      (buffer-local-value buffer 'buffer-saved-size -1))
    (define (set!buffer-saved-size buffer value)
      (set-buffer-local-value! buffer 'buffer-saved-size value))

    (define (buffer-left-margin buffer)
      ;; The column `indent-to-left-margin' and the fill commands indent
      ;; to: GNU Emacs's `left-margin', a buffer-local DEFVAR_PER_BUFFER
      ;; whose default is 0 (`buffer.c:4905').
      ;;--------------------------------------------------------------
      (buffer-local-value buffer 'left-margin 0))
    (define (set!buffer-left-margin buffer value)
      (set-buffer-local-value! buffer 'left-margin value))
    (define (buffer-left-margin-width buffer)
      ;; GNU Emacs's `left-margin-width' (`buffer.c:5539`): "Width of
      ;; left display margin in character units. ... A value of nil means
      ;; no margin, or the margin's default width." Buffer-local, 0 by
      ;; default.
      ;;--------------------------------------------------------------
      (buffer-local-value buffer 'left-margin-width 0))
    (define (set!buffer-left-margin-width buffer value)
      (set-buffer-local-value! buffer 'left-margin-width value))
    (define (buffer-right-margin-width buffer)
      ;; GNU Emacs's `right-margin-width' (`buffer.c:5547`), the right
      ;; mirror of `left-margin-width'.
      ;;--------------------------------------------------------------
      (buffer-local-value buffer 'right-margin-width 0))
    (define (set!buffer-right-margin-width buffer value)
      (set-buffer-local-value! buffer 'right-margin-width value))
    (define (buffer-fringes-outside-margins buffer)
      ;; GNU Emacs's `fringes-outside-margins' (`buffer.c:5573`): "Non-nil
      ;; means display fringes outside display margins." Buffer-local, nil
      ;; by default.
      ;;--------------------------------------------------------------
      (buffer-local-value buffer 'fringes-outside-margins #f))
    (define (set!buffer-fringes-outside-margins buffer value)
      (set-buffer-local-value! buffer 'fringes-outside-margins value))
    (define (buffer-auto-fill-function buffer)
      ;; The function `internal_self_insert' calls after inserting a
      ;; space or a newline: GNU Emacs's `auto-fill-function', a
      ;; buffer-local DEFVAR_PER_BUFFER of `buffer.c:5425' whose default
      ;; is nil. `auto-fill-mode' sets it to
      ;; `normal-auto-fill-function' (`do-auto-fill').
      ;;--------------------------------------------------------------
      (buffer-local-value buffer 'auto-fill-function #f))
    (define (set!buffer-auto-fill-function buffer value)
      (set-buffer-local-value! buffer 'auto-fill-function value))
    (define (buffer-hscroll-margin buffer)
      ;; How close to the window's left or right edge point may sit before
      ;; auto hscrolling starts scrolling: GNU Emacs's `hscroll-margin',
      ;; a buffer-local DEFVAR_INT of `xdisp.c' whose default is 5.
      ;;--------------------------------------------------------------
      (buffer-local-value buffer 'hscroll-margin 5))
    (define (set!buffer-hscroll-margin buffer value)
      (set-buffer-local-value! buffer 'hscroll-margin value))
    (define (buffer-hscroll-step buffer)
      ;; How far auto hscrolling moves the view when it scrolls: GNU
      ;; Emacs's `hscroll-step', a buffer-local DEFVAR_* of `xdisp.c'
      ;; whose default is 0, which does not mean no scrolling - it means
      ;; put point at the window's horizontal centre
      ;; (`hscroll_window_tree', `xdisp.c:16851-16860': when the step is
      ;; neither a float nor a positive integer,
      ;; `hscroll = max (0, it.current_x - text_area_width / 2)'). An
      ;; integer N means scroll in columns, a float a fraction of the
      ;; window's width; those two are not ported, and any non-zero value
      ;; acts as 0 does here.
      ;;--------------------------------------------------------------
      (buffer-local-value buffer 'hscroll-step 0))
    (define (set!buffer-hscroll-step buffer value)
      (set-buffer-local-value! buffer 'hscroll-step value))
    (define (buffer-cursor-in-non-selected-windows buffer)
      ;; What to draw in a window that is not selected, when this buffer
      ;; is in it: GNU Emacs's `cursor-in-non-selected-windows', another
      ;; of `buffer.c''s. `t' means the usual cursor type modified - a
      ;; filled box becomes hollow, a bar a narrower bar - and nil means
      ;; no cursor at all; any other value is a cursor type of its own.
      ;;--------------------------------------------------------------
      (buffer-local-value buffer 'cursor-in-non-selected-windows #t))
    (define (set!buffer-cursor-in-non-selected-windows buffer value)
      (set-buffer-local-value! buffer 'cursor-in-non-selected-windows value))
    (define (mark-active)
      ;; Whether the mark is active: GNU Emacs's `mark-active', which
      ;; `buffer.c' declares as a per-buffer variable - each buffer has
      ;; its own, so switching buffers does not carry the region with it.
      ;;--------------------------------------------------------------
      (buffer-local-value (current-buffer) 'mark-active #f))
    (define (set!mark-active flag)
      (set-buffer-local-value! (current-buffer) 'mark-active (and flag #t)))
    (define buffer-name
      ;; The name of BUFFER: GNU Emacs's `buffer-name' (buffer.c:1302):
      ;; "Return the name of BUFFER, as a string. BUFFER defaults to the
      ;; current buffer. Return nil if BUFFER has been killed."
      ;;
      ;; BUFFER is optional - the C's DEFUN is `0, 1, 0' - and `(buffer-name)'
      ;; is how the .el code this tree ports usually spells it. A required
      ;; BUFFER answered "Wrong number of arguments" instead.
      ;;
      ;; A killed buffer's name is nil, because `kill-buffer' clears it -
      ;; that is what the C answers nil *for*, and it is the test the
      ;; Dired buffer registry makes. Answering `*scratch*' for it, which
      ;; is what this did, made a killed buffer look alive and left it in
      ;; the registry for ever.
      ;;
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed one-argument clause.
      ;;--------------------------------------------------------------
      (case-lambda
       ((buffer) (text-editor-buffer-name (or buffer (current-buffer))))
       (rest
        (text-editor-buffer-name (or (and (pair? rest) (car rest))
                                     (current-buffer))))))
    (define (set!buffer-name buffer name)
      ;; Name BUFFER: what Emacs's `rename-buffer' ends with. Use
      ;; `RENAME-BUFFER' to keep the list consistent, which is why that is
      ;; the function Emacs has and this one is its last step.
      ;;--------------------------------------------------------------
      (set!text-editor-buffer-name buffer name))
    (define (get-buffer name)
      ;; The buffer called NAME, or false: GNU Emacs's `get-buffer`.
      ;;
      ;; **"If BUFFER-OR-NAME is a buffer instead of a string, return it
      ;; as is, even if it has been killed"** - the docstring's second
      ;; sentence, and the `BUFFERP (buffer-or-name)` arm of the C
      ;; (`buffer.c:5043`). Without it a window state, which names its
      ;; buffers *as buffers* when it is not writable
      ;; (`window-state-get`), found nothing and `window-state-put`
      ;; restored the layout with the wrong buffer in every window.
      ;;--------------------------------------------------------------
      (if (bufferp name)
          name
          (let ((entry (assoc name (*buffer-list*))))
            (and entry (cdr entry)))))
    (define (generate-new-buffer-name name . args)
      ;; A name no buffer has, based on NAME: GNU Emacs's
      ;; `generate-new-buffer-name'. If NAME is free it is returned;
      ;; otherwise `<N>' is appended with N counting from 2 until one is.
      ;; Emacs's optional second argument is a name it is all right to
      ;; return even though a buffer has it.
      ;;--------------------------------------------------------------
      (let ((ignore (if (pair? args) (car args) #f)))
        (cond
         ((and ignore (string=? name ignore)) name)
         ((not (get-buffer name)) name)
         (else
          (let loop ((n 2))
            (let ((candidate (string-append name
                                            "<"
                                            (number->string n)
                                            ">")))
              (if (get-buffer candidate)
                  (loop (+ 1 n))
                  candidate)))))))
    (define *uniquify--rename-buffer-advice-function*
      ;; The seam for `uniquify--rename-buffer-advice`.  Emacs 31 calls
      ;; it directly from `Frename_buffer` (`buffer.c:1742`); uniquify.el
      ;; is above this library here (it renames buffers), so uniquify.scm
      ;; installs the procedure as it loads.
      ;;--------------------------------------------------------------
      (make-parameter #f))

    (define (rename-buffer newname . args)
      ;; Give the *current buffer* the name NEWNAME: GNU Emacs's
      ;; `rename-buffer'. With a second argument the name is made unique
      ;; rather than raising an error when it is taken - Emacs's UNIQUE.
      ;;
      ;; **The current buffer, not a BUFFER argument.** The C acts on
      ;; `current_buffer', and this took a buffer first until
      ;; `occur-rename-buffer' and `rename-uniquely' needed the DEFUN as
      ;; Emacs has it. The interactive spec (read a name; prefix arg for
      ;; UNIQUE) is not carried: it reads with `read-string', which is
      ;; the minibuffer's, and that library is above this one.
      ;;--------------------------------------------------------------
      (let* ((buffer (current-buffer))
             (unique (if (pair? args) (car args) #f))
             (name (if unique
                       (generate-new-buffer-name newname (buffer-name buffer))
                       newname)))
        (when (and (not unique) (get-buffer name))
          (error "Buffer name already in use" name))
        (let ((old (buffer-name buffer)))
          (set!buffer-name buffer name)
          (*buffer-list*
           (map (lambda (entry)
                  (if (string=? (car entry) old)
                      (cons name (cdr entry))
                      entry))
                (*buffer-list*)))
          (run-buffer-list-update-hook!)
          ;; Emacs calls `uniquify--rename-buffer-advice` with the
          ;; *requested* name and UNIQUE (`buffer.c:1742`).
          (let ((advice (*uniquify--rename-buffer-advice-function*)))
            (when advice (advice newname unique)))
          name)))
    ;;----------------------------------------------------------------
    ;; Making a buffer
    (define (register-buffer! buffer name)
      ;; Put a new buffer at the front of the list: what Emacs's
      ;; `Fget_buffer_create' does with `Vbuffer_alist', and why a buffer
      ;; just made is the most recently used one.
      ;;--------------------------------------------------------------
      (set!buffer-name buffer name)
      (*buffer-list* (cons (cons name buffer) (*buffer-list*)))
      (run-buffer-list-update-hook!)
      buffer)
    (define (generate-new-buffer name . rest)
      ;; A new buffer with a name based on NAME but unique: GNU Emacs's
      ;; `generate-new-buffer'. Emacs's optional second argument,
      ;; INHIBIT-BUFFER-HOOKS, is about *hooks* rather than the name -
      ;; there are no buffer hooks here yet, so it is accepted and has
      ;; no effect.
      ;;--------------------------------------------------------------
      (let ((buffer (allocate-buffer)))
        (register-buffer! buffer (generate-new-buffer-name name))
        (init-buffer! buffer)
        buffer))
    (define (get-buffer-create name)
      ;; The buffer called NAME, made if there is none: GNU Emacs's
      ;; `get-buffer-create'. This is the way to reach a buffer by name -
      ;; `*Completions*', `*Messages*' - and get the same one every time.
      ;;--------------------------------------------------------------
      (or (get-buffer name)
          (let ((buffer (allocate-buffer)))
            (register-buffer! buffer name)
            (init-buffer! buffer)
            buffer)))
    (define (find-buffer-visiting filename)
      ;; The buffer whose file FILENAME is, or #f: GNU Emacs's
      ;; `find-buffer-visiting' (`buffer.c''s `Ffind_buffer_visiting'
      ;; through `get-file-buffer'), which `write-file' and
      ;; `set-visited-file-name' ask before they re-home a buffer - Emacs
      ;; warns when another buffer would be visiting the same file.
      ;;--------------------------------------------------------------
      (let scan ((buffers (buffer-list)))
        (cond ((null? buffers) #f)
              ((and (buffer-file-name (car buffers))
                    (string=? (buffer-file-name (car buffers)) filename))
               (car buffers))
              (else (scan (cdr buffers))))))
    (define (init-buffer! buffer)
      ;; Give a buffer just made the slots and flags Emacs gives a new
      ;; buffer: read-write, unmodified, with no file and an empty local
      ;; keymap. (Emacs also runs `buffer-list-update-hook' and gives the
      ;; buffer a major mode, a syntax table, buffer-local defaults and a
      ;; marker for point; those wait for the features that need them.)
      ;;--------------------------------------------------------------
      ;; Not `set-buffer-modified-p': the modified state of a buffer just
      ;; made is not set at all - `allocate_buffer' writes the counters
      ;; themselves, `BUF_MODIFF (b) = 1' and `BUF_SAVE_MODIFF (b) = 1'
      ;; (`buffer.c:630-631'), and `1 < 1' is false. `NEW-TEXT-EDITOR'
      ;; writes the same two, which is where those lines live here.
      (set!buffer-read-only buffer #f)
      (set!text-editor-file-name buffer #f)
      (set!buffer-local-keymap buffer #f)
      ;; `reset_buffer` (`buffer.c:1093`): "bset_directory (b,
      ;; current_buffer ? BVAR (current_buffer, directory) : Qnil)" - a
      ;; new buffer inherits the *current* buffer's `default-directory`.
      ;; That is what makes `(with-temp-buffer default-directory)' answer
      ;; the outer buffer's (measured on Emacs 31.1), and a ported
      ;; function that runs a process inside `with-temp-buffer` - every
      ;; Magit plumbing call - depends on it. The raw `*current-buffer*`,
      ;; not `(current-buffer)`: the C reads `current_buffer`, which has
      ;; no frame fallback.
      (when (*current-buffer*)
        (set!buffer-default-directory
         buffer (buffer-default-directory (*current-buffer*))))
      buffer)
    (define (other-buffer . args)
      ;; A buffer other than the one named: GNU Emacs's `other-buffer',
      ;; which returns the most recently used buffer that is not the
      ;; current one - what a command wants when it has to have *some*
      ;; buffer and does not care which.
      ;;
      ;; The optional argument is the buffer to avoid, and #f means the
      ;; current one. When there is no other buffer Emacs makes
      ;; `*scratch*' rather than answer with nothing, so that a window is
      ;; never left showing a buffer that does not exist.
      ;;--------------------------------------------------------------
      (let* ((avoid (if (pair? args) (car args) #f))
             (avoid (if avoid
                        (if (bufferp avoid) avoid (get-buffer avoid))
                        (current-buffer))))
        (let loop ((rest (*buffer-list*)))
          (cond
           ((null? rest)
            ;; Emacs's `Fother_buffer` creates a buffer rather than fail:
            ;; it calls `get-scratch-buffer-create` when it has one to
            ;; call, and the seam is how this library reaches it.
            (if (*other-buffer-scratch-function*)
                ((*other-buffer-scratch-function*))
                (get-buffer-create *scratch-buffer-name*)))
           ((eq? (cdar rest) avoid) (loop (cdr rest)))
           ;; **A hidden buffer is never a candidate**: `BUFFER_HIDDEN_P
           ;; (b)` (`buffer.h:1152`) is "its name starts with a space",
           ;; and `candidate_buffer` (`buffer.c:1748`) tests it before
           ;; anything else. Emacs's ` *Minibuf-0*`, ` *Echo Area 0*` and
           ;; the rest are hidden for exactly this reason - a window that
           ;; has to show *some* buffer must not show one of those.
           ((%buffer-hidden? (cdar rest)) (loop (cdr rest)))
           (else (cdar rest))))))

    (define (%buffer-hidden? buffer)
      ;; GNU Emacs's `BUFFER_HIDDEN_P` (`buffer.h:1152`): "Convenient
      ;; check whether buffer B is hidden (i.e. its name starts with a
      ;; space)." The C is a macro over the name, not a stored flag.
      ;;--------------------------------------------------------------
      (let ((name (buffer-name buffer)))
        (and (> (string-length name) 0)
             (char=? (string-ref name 0) #\space))))
    (define (bury-buffer . args)
      ;; Move a buffer to the end of the list, so that `OTHER-BUFFER' will
      ;; not choose it until there is nothing else: GNU Emacs's
      ;; `bury-buffer', whose argument defaults to the current buffer.
      ;;--------------------------------------------------------------
      (let* ((thing (if (pair? args) (car args) #f))
             (buffer (cond ((not thing) (current-buffer))
                           ((bufferp thing) thing)
                           (else (get-buffer thing)))))
        (when buffer
          (let* ((name (buffer-name buffer)))
            (*buffer-list*
             (let loop ((rest (*buffer-list*)) (moved '()))
               (cond ((null? rest) (reverse moved))
                     ((string=? (caar rest) name) (loop (cdr rest) moved))
                     (else (loop (cdr rest) (cons (car rest) moved))))))
            (*buffer-list*
             (append (*buffer-list*)
                     (list (cons name buffer))))
            (run-buffer-list-update-hook!)))
        buffer))
    (define (%kill-buffer . args)
      ;; Kill a buffer: GNU Emacs's `kill-buffer'. The optional argument
      ;; is the buffer, or its name; with none, the current buffer.
      ;;
      ;; Emacs asks `kill-buffer-query-functions' first and kills nothing
      ;; if one of them says no, which is where the "Buffer modified; kill
      ;; anyway?" question belongs. The buffer then leaves the list, leaves
      ;; every window that was showing it (given another buffer), and
      ;; returns its name - or false when the question was answered no.
      ;;
      ;; What is *not* here, with what Emacs does about it: running
      ;; `kill-buffer-hook' (a buffer-local variable, and buffer-local
      ;; variables are only the slot mechanism so far), killing the
      ;; buffer's process (there are no processes), and
      ;; `kill-buffer-query-functions'' `buffer-offer-save' branch (the
      ;; saving question is `files.el''s, which asks it its own way).
      ;;--------------------------------------------------------------
      (let* ((thing (if (pair? args) (car args) #f))
             (buffer (cond ((not thing) (current-buffer))
                           ((bufferp thing) thing)
                           (else (get-buffer thing)))))
        (unless (bufferp buffer)
          (error "No such buffer" thing))
        (let* ((name (buffer-name buffer))
               ;; Emacs's nil is this tree's #f as well as '(): an
              ;; unbound-everywhere option answers #f, and the C's
              ;; `(while (consp tail) ...)' walks nothing.
              ;; **`inhibit_buffer_hooks`** (`buffer.c:1992`: "if
              ;; (!b->inhibit_buffer_hooks) run_hook (...)"): an indirect
              ;; buffer made with INHIBIT-BUFFER-HOOKS set asks, and
              ;; hooks, for nothing.
              (inhibit-hooks (let ((v (buffer-local-value
                                       buffer 'inhibit-buffer-hooks #f)))
                               (and v #t)))
              (refused (and (not inhibit-hooks)
                            (let loop ((rest (or (*kill-buffer-query-functions*) '())))
                              (cond ((null? rest) #f)
                                    ((not ((car rest))) #t)
                                    (else (loop (cdr rest))))))))
          (if refused
              #f
              (begin
              ;; "Then run the hooks" (`buffer.c:1999'): the C runs
              ;; `kill-buffer-hook` here, after the query functions and
              ;; before `replace_buffer_in_windows`. "Run hooks with the
              ;; buffer to be killed as the current buffer"
              ;; (`buffer.c:1946', `set_buffer_internal') - so the hook
              ;; reads the dying buffer's own buffer-locals, which is
              ;; what `occur--garbage-collect-revert-args` needs.
              (unless inhibit-hooks
                (parameterize ((*current-buffer* buffer))
                  (for-each (lambda (function) (function))
                            (*kill-buffer-hook*))))
              ;; "When we kill an ordinary buffer which shares its buffer
              ;; text with indirect buffer(s), we must kill indirect
              ;; buffer(s) too" (`buffer.c:2019'). A base buffer whose
              ;; indirect buffer refuses to die is an error in the C; the
              ;; same is said here, after the attempt.
              (unless (%buffer-base-buffer buffer)
                (for-each
                 (lambda (other)
                   (when (eq? (%buffer-base-buffer other) buffer)
                     (%kill-buffer other)
                     (when (buffer-live-p other)
                       (error "Unable to kill buffer whose indirect buffer `~a' cannot be killed"
                              (buffer-name other)))))
                 (buffer-list)))
              ;; "Make this buffer not be current. Exit if it is the sole
              ;; visible buffer." - the C's
              ;;
              ;;   if (b == current_buffer)
              ;;     { tem = Fother_buffer (buffer, Qnil, Qnil);
              ;;       Fset_buffer (tem);
              ;;       if (b == current_buffer) return Qnil; }
              ;;
              ;; (buffer.c:2046-2052), and it *gives up* when there is
              ;; nothing else to show - the buffer is left alive and the
              ;; answer is nil. Without it the killed buffer stayed
              ;; current, so a *second* `C-x k' read its name - which the
              ;; kill clears, below - and `(string-append "Killed " #f)'
              ;; answered with `wrong type (expecting string) #f'. That is
              ;; why it only happened sometimes: it takes killing the
              ;; current buffer twice.
              (let ((switched
                     (if (eq? (current-buffer) buffer)
                         (begin
                           (set-buffer (other-buffer buffer))
                           (not (eq? (current-buffer) buffer)))
                         #t)))
               (if (not switched)
                   #f
                   (begin
                (*buffer-list*
                 (let loop ((rest (*buffer-list*)))
                   (cond ((null? rest) '())
                         ((eq? (cdar rest) buffer) (loop (cdr rest)))
                         (else (cons (car rest) (loop (cdr rest)))))))
                ;; A window may not be left showing a buffer that is
                ;; gone: `replace_buffer_in_windows' (`window.c:3722'),
                ;; which the C calls here for the same reason - before the
                ;; buffer leaves the list, so `other_buffer' cannot hand
                ;; the dying buffer back. It is the window code's
                ;; function, so it arrives through the seam above.
                ((*replace-buffer-in-windows-function*) buffer)
                ;; "Unchain all markers of this buffer and its indirect
                ;; buffers and leave them pointing nowhere"
                ;; (`buffer.c:2135`); the indirects were killed above.
                ((*unchain-buffer-markers-function*) buffer)
                ;; "delete_all_overlays (b); free_buffer_overlays (b);"
                ;; (`buffer.c:2153'): every overlay the buffer had is
                ;; taken out of the tree and left in no buffer, so the
                ;; overlay objects a caller still holds answer nil for
                ;; their buffer, their start and their end.
                (delete-all-overlays buffer)
                (set!buffer-overlays-tree buffer #f)
                (hashq-remove! buffer-slots-table buffer)
                ;; Emacs sets the killed buffer's `name' to nil and keeps
                ;; the old one in `last_name'. That nil *is* why
                ;; `buffer-name' answers nil for a killed buffer - the
                ;; test in `dired-buffers-for-dir' and
                ;; `dired-find-buffer-nocreate' is exactly it. The
                ;; `last-name' half is `buffer-last-name', not ported.
                (set!buffer-name buffer #f)
                ;; A dead indirect buffer has no base any more
                ;; (`buffer.c:2169`: `b->indirections == -1`, then the
                ;; base's count drops and the pointer is cleared).
                (set!%buffer-base-buffer buffer #f)
                (run-buffer-list-update-hook!)
                name))))))))
    ;;----------------------------------------------------------------
    ;; The slots a buffer has besides its text
    ;;
    ;; Emacs keeps `keymap', `local_var_alist' and the buffer-local
    ;; variables in the buffer struct. They are in a weak table here -
    ;; weak because a table holding its keys strongly would keep every
    ;; killed buffer alive - and the table is per buffer rather than one
    ;; slot per fact so that a buffer-local variable can be any name a
    ;; ported Elisp sets, which is what `setq-local' needs.
    ;;----------------------------------------------------------------
    ;; Overlays
    ;;
    ;; GNU Emacs's `buffer.c''s other half. An overlay is a *range of the
    ;; buffer* with properties on it, as against a text property, which is
    ;; on the characters: an overlay is an object you make, move and
    ;; delete; and when several cover one character the one with the
    ;; highest `priority' wins.
    ;;
    ;; **Its two ends are an interval-tree node, as they are in Emacs
    ;; 29.1 and later**, not a pair of markers. `struct Lisp_Overlay'
    ;; (`lisp.h') holds `interval' - an `itree_node' whose BEGIN and END
    ;; are the ends, and whose `front_advance' and `rear_advance' flags
    ;; say which side text inserted at an end belongs to - and the
    ;; buffer's `overlays' field is the tree those nodes live in
    ;; (`buffer.h:718'). Text does not move them by walking them:
    ;; `insdel.c' calls `adjust_overlays_for_insert'/`_delete', which are
    ;; the tree's `itree_insert_gap'/`itree_delete_gap' - one offset on a
    ;; subtree, O(log n).
    ;;
    ;; **What this replaced, and why it mattered.** The overlays used to
    ;; be a plain list per buffer in order by start, with the two ends
    ;; being markers. Every `make-overlay' was a linear insertion-sort,
    ;; every `delete-overlay' another walk, and every `overlays-at' a
    ;; walk of the whole list - and isearch's lazy highlight makes one
    ;; overlay per match on *every* keystroke, so a screenful of matches
    ;; was quadratic in both directions. That was the pre-29.1 Emacs
    ;; model, which Emacs replaced for exactly this reason
    ;; (`etc/NEWS.29': "speed up all the operations that involve
    ;; overlays, especially when there are lots of them in a buffer").
    ;;
    ;; Positions are the *engine's*, one-based - what `build-marker' takes
    ;; and what `(schemacs textprop)' reads. `get-char-property' is
    ;; the seam the two meet at, and says so in its own comment.
    ;;
    ;; Not ported, each because the property it serves is not here:
    ;; the modification hooks (`buffer.c''s `report_overlay_modification')
    ;; and the `window' property, which limits an overlay to one window.
    ;; `before-string'/`after-string' are not carried by `overlay_strings'
    ;; either - `xdisp.scm' reads the two properties itself where it needs
    ;; them - and there is no indirect-buffer branch, there being no
    ;; indirect buffers.
    ;;------------------------------------------------------------------
    ;; `*inhibit-read-only*' is GNU Emacs's `inhibit-read-only'
    ;; (`buffer.c':5885), which is where Emacs defines it - but it is
    ;; *read* by `insdel.c', on every insertion and deletion, and that is
    ;; the library this one is built on. A Guile library cannot be
    ;; imported by the library it imports, so the variable is held in
    ;; `(schemacs editor engine)' and re-exported here, exactly as
    ;; `*text-property-offset-function*' is. Everything that imports it
    ;; from here still reaches it.
    ;;
    ;; "Non-nil means disregard read-only status of buffers or
    ;; characters." A global in Emacs - not buffer-local - which is what
    ;; makes `(let ((inhibit-read-only t)) ...)' the way a command writes
    ;; into a read-only buffer. It is a parameter here, as this tree keeps
    ;; the flags that Elisp let-binds, so a command writes
    ;; `(parameterize ((*inhibit-read-only* #t)) ...)'.
    (define (overlay-current-buffer)
      ;; The buffer the overlay functions act on - Emacs's
      ;; `current_buffer'. `(current-buffer)' *raises* when there is no
      ;; frame to ask, and the redisplay asks for overlays at a position
      ;; in a buffer there may be none of: a test that draws a line with
      ;; nothing current is exactly that case.
      ;;--------------------------------------------------------------
      (guard (e (#t #f)) (current-buffer)))
    (define (buffer-has-overlays? buffer)
      ;; GNU Emacs's `buffer_has_overlays' (`buffer.h:1352'): "Non-zero
      ;; if current buffer has overlays." The tree exists only once an
      ;; overlay has been made (`add_buffer_overlay').
      ;;--------------------------------------------------------------
      (and buffer (not (itree-empty-p (buffer-overlays-tree buffer)))))
    (define (buffer-overlays buffer)
      ;; Every overlay of BUFFER, in ascending order by start - this
      ;; tree's helper, which the redisplay asks before it takes its
      ;; no-properties shortcut. GNU Emacs's `overlay-lists' below is the
      ;; Lisp door onto the same information.
      ;;
      ;; A buffer with no overlays has none, and *no buffer at all* has
      ;; none either - the redisplay asks this for a position in a buffer
      ;; there may not be one of, which is what a test that draws a line
      ;; with no current buffer does.
      ;;--------------------------------------------------------------
      (if (not (buffer-has-overlays? buffer))
          '()
          (let ((iter (itree-iterator-start
                       (make<itree-iterator> #f 0 0 0 'ascending)
                       (buffer-overlays-tree buffer)
                       *ptrdiff-min* *ptrdiff-max* 'ascending)))
            (let loop ((node (itree-iterator-next iter)) (acc '()))
              (if node
                  (loop (itree-iterator-next iter)
                        (cons (itree-node-data node) acc))
                  (reverse acc))))))
    (define-record-type <overlay-type>
      (make<overlay> buffer interval plist)
      overlayp
      (buffer   overlay-buffer     %set-overlay-buffer!)
      ;; ^ `struct Lisp_Overlay''s `buffer', which is what says whether
      ;; the overlay is in a buffer at all: `OVERLAY_BUFFER' is nil for a
      ;; deleted one.
      (interval overlay-interval   %set-overlay-interval!)
      ;; ^ `struct Lisp_Overlay''s `interval': the `itree_node' holding
      ;; the begin, the end and the two advance flags. It is the node's
      ;; `data' that points back here (`build-overlay').
      (plist    %overlay-properties %set!overlay-properties!))
    (define (build-overlay front-advance rear-advance plist)
      ;; `build_overlay' (`alloc.c:3630'): "Return a new (deleted)
      ;; overlay with PLIST."
      ;;
      ;; The node and the overlay point at each other: the node's `data'
      ;; is the overlay (`itree_node_init (node, front_advance,
      ;; rear_advance, overlay)') and the overlay's `interval' is the
      ;; node - the same pair `struct Lisp_Overlay' has.
      ;;--------------------------------------------------------------
      (let* ((overlay (make<overlay> #f #f plist))
             (node (make<itree-node> #f #f #f 0 0 0 0 0 #f #f #f #f)))
        (itree-node-init node front-advance rear-advance overlay)
        (%set-overlay-interval! overlay node)
        overlay))
    (define (%copy-overlays source target)
      ;; `copy_overlays` (`buffer.c`, static): "Set up the overlay
      ;; structures of TARGET to be copies of the overlays of SOURCE."
      ;; Used by `clone_per_buffer_values`, which is the CLONE arm of
      ;; `make-indirect-buffer` (`buffer.c:935`).
      ;;--------------------------------------------------------------
      (for-each
       (lambda (overlay)
         (let ((copy (make-overlay (overlay-start overlay)
                                   (overlay-end overlay)
                                   target
                                   (overlay-front-advance overlay)
                                   (overlay-rear-advance overlay))))
           (let loop ((props (overlay-properties overlay)))
             (when (pair? props)
               (when (pair? (cdr props))
                 (overlay-put copy (car props) (cadr props)))
               (loop (cddr props))))))
       (buffer-overlays source))
      target)

    (define (overlay-start overlay)
      ;; GNU Emacs's `overlay-start': "Return the start position of
      ;; OVERLAY." That is `OVERLAY_START' (`buffer.h:1495'), which is
      ;; `itree_node_begin (ov->buffer->overlays, ov->interval)' - the
      ;; validating read, because the node may be dirty. A deleted
      ;; overlay is in no buffer and its start is nil, as the C's is.
      ;;--------------------------------------------------------------
      (and (overlayp overlay)
           (let ((buffer (overlay-buffer overlay)))
             (and buffer
                  (itree-node-begin-of (buffer-overlays-tree buffer)
                                       (overlay-interval overlay))))))
    (define (overlay-front-advance overlay)
      ;; GNU Emacs's `OVERLAY_FRONT_ADVANCE_P` (`buffer.h`): whether the
      ;; overlay's start marker advances when text is inserted there.
      ;; The C is a macro over `ov->interval->front_advance`, and it is
      ;; what `get-pos-property` (`editfns.c:275`) and `find_field` ask
      ;; when deciding whether an overlay would cover a character
      ;; inserted at a position.
      ;;--------------------------------------------------------------
      (itree-node-front-advance (overlay-interval overlay)))

    (define (overlay-rear-advance overlay)
      ;; GNU Emacs's `OVERLAY_REAR_ADVANCE_P` (`buffer.h`): whether text
      ;; inserted at the overlay's end is inside it.
      ;;--------------------------------------------------------------
      (itree-node-rear-advance (overlay-interval overlay)))

    (define (overlay-end overlay)
      ;; GNU Emacs's `overlay-end': "Return the end position of OVERLAY."
      ;;--------------------------------------------------------------
      (and (overlayp overlay)
           (let ((buffer (overlay-buffer overlay)))
             (and buffer
                  (itree-node-end-of (buffer-overlays-tree buffer)
                                     (overlay-interval overlay))))))
    (define *overlay-property-alias-function* (make-parameter #f))
    ;; ^ `char-property-alias-alist`'s reader, for `overlay-get`. The C's
    ;; `Foverlay_get` is `lookup_char_property (plist, prop, false)`,
    ;; which consults the alias alist as well as the category - and that
    ;; alist lives in `intervals.scm`, which is *above* this library, so
    ;; it arrives through a seam. `intervals.scm` installs it as it
    ;; loads.

    (define (overlay-properties overlay)
      ;; GNU Emacs's `overlay-properties' (`buffer.c:4124'): "Return the
      ;; list of properties of overlay OVERLAY." Emacs's answer is a
      ;; **plist** (`(face bold keymap ...)`); this library stores the
      ;; properties as an **alist** - the C's doubly-linked `ov->plist`
      ;; is a pair list, and `overlay-put'/`overlay-get' here keep one -
      ;; so the public accessor is the conversion. It was returning the
      ;; internal alist, which any code written against Emacs's contract
      ;; (`plist-get', `plist-member') cannot read; `magit--overlay-at`
      ;; is the first such caller.
      ;;--------------------------------------------------------------
      (let loop ((l (%overlay-properties overlay)) (acc '()))
        (if (null? l)
            (reverse acc)
            (loop (cdr l) (cons (cdar l) (cons (caar l) acc))))))

    (define (overlay-get overlay prop)
      ;; GNU Emacs's `overlay-get' (`buffer.c:4067'): "Get the property
      ;; of overlay OVERLAY with property name PROP." It is the C's
      ;; `lookup_char_property` with TEXTPROP false: the overlay's own
      ;; plist first, then the `category' symbol's property for it, then
      ;; an alias from `char-property-alias-alist' - and *not* the
      ;; default text properties, which are a text property's.
      ;;
      ;; The category arm is what makes a button overlay answer its
      ;; type's `type`, `face` and `keymap` (Emacs returns `button` for
      ;; an untyped `make-button` overlay's type); the alias arm is what
      ;; makes an overlay carrying `font-lock-face` answer `face`.
      ;;--------------------------------------------------------------
      (let* ((plist (%overlay-properties overlay))
             (cell (assq prop plist)))
        (if cell
            (cdr cell)
            (let* ((cat (assq 'category plist))
                   (fallback (and cat
                                  (symbol? (cdr cat))
                                  (get (cdr cat) prop))))
              (if fallback
                  fallback
                  (let ((alias (and (*overlay-property-alias-function*)
                                    (assq prop
                                          ((*overlay-property-alias-function*))))))
                    (let loop ((rest (if alias (cdr alias) '())))
                      (cond ((null? rest) #f)
                            ((assq (car rest) plist)
                             (cdr (assq (car rest) plist)))
                            (else (loop (cdr rest)))))))))))
    (define (modify-overlay buffer start end)
      ;; GNU Emacs's `modify_overlay` (`buffer.c:3689`): "Record that an
      ;; overlay was modified in range START..END" - which is how the
      ;; redisplay learns that a window's glyphs are out of date when no
      ;; text changed.
      ;;
      ;; **This is what makes a highlight appear.** `window_outdated`
      ;; (`window.c:231`) asks *two* ticks, `w->last_modified` against
      ;; `MODIFF` and `w->last_overlay_modified` against `OVERLAY_MODIFF`,
      ;; because moving an overlay does not touch the text. Measured
      ;; without it, once the redisplay began skipping windows whose
      ;; matrices still looked good: a search match and an active region
      ;; were not drawn at all on the GTK front end, and the pty battery's
      ;; `region-highlight`, `isearch-highlight` and `isearch-multiline`
      ;; failed on the terminal when it was tried there too.
      ;;
      ;; Two parts of the C are not carried, each because nothing here
      ;; reads what it writes: `BUF_LAST_MODIFIED_POS` and the
      ;; `BUF_SAVE_MODIFF` clamp, and `bset_redisplay` (`BUF_REDISPLAY`),
      ;; whose one reader is `redisplay_window`'s "this buffer was
      ;; flagged" branch - the raised tick is this tree's statement of the
      ;; same fact.
      ;;--------------------------------------------------------------
      (when (> start end)
        (let ((temp start))
          (set! start end)
          (set! end temp)))
      ;; `BUF_COMPUTE_UNCHANGED (buf, start, end)` (`buffer.c:3710`),
      ;; before the tick is raised.
      (%buf-compute-unchanged! (text-editor-text buffer) start end)
      ;; `modiff_incr (&BUF_OVERLAY_MODIFF (buf), 1)`: a change of one
      ;; character, so the counter rises by `elogb (1) + 1` = 1.
      (set!buffer-text-overlay-modiff
       (text-editor-text buffer)
       (+ (buffer-text-overlay-modiff (text-editor-text buffer)) 1)))

    (define (overlay-put overlay prop value)
      ;; GNU Emacs's `overlay-put': "Set the property of overlay OVERLAY
      ;; with property name PROP to the value VALUE. ... Return VALUE."
      ;;--------------------------------------------------------------
      (let* ((cell (assq prop (%overlay-properties overlay)))
             ;; "changed = !EQ (XCAR (XCDR (tail)), value)" / "changed =
             ;; !NILP (value)" when the property is not there yet
             ;; (`buffer.c:4072`, `:4081').
             (changed (not (eq? (and cell (cdr cell)) value))))
        (%set!overlay-properties!
         overlay
         (cons (cons prop value)
               (let loop ((l (%overlay-properties overlay)))
                 (cond ((null? l) '())
                       ((eq? (caar l) prop) (loop (cdr l)))
                       (else (cons (car l) (loop (cdr l))))))))
        ;; "if (changed) modify_overlay" (`buffer.c:4090') - the property
        ;; list is what the redisplay reads, so a changed plist is a
        ;; changed display even though the text and the range are
        ;; untouched.
        (let ((buffer (overlay-buffer overlay)))
          (when (and changed buffer)
            (modify-overlay buffer
                            (overlay-start overlay) (overlay-end overlay)))
          ;; "if (EQ (prop, Qevaporate) && ! NILP (value) && (OVERLAY_START
          ;; (overlay) == OVERLAY_END (overlay))) Fdelete_overlay (overlay);"
          ;; (`buffer.c:4107') - an empty overlay that asks to evaporate
          ;; has no text to sit on, so setting the property that says so
          ;; is what removes it.
          (when (and buffer
                     (eq? prop 'evaporate)
                     value
                     (= (overlay-start overlay) (overlay-end overlay)))
            (delete-overlay overlay)))
        value))
    (define (overlay-priority overlay)
      ;; The C's `make_sortvec_item' (buffer.c:3304): the `priority'
      ;; property if there is one - an integer, or a cons of the
      ;; priority and a secondary one - and zero otherwise.
      ;;--------------------------------------------------------------
      (let ((p (overlay-get overlay 'priority)))
        (cond ((not p) 0)
              ((integer? p) p)
              ((pair? p) (if (integer? (car p)) (car p) 0))
              (else 0))))
    (define (add-buffer-overlay! buffer overlay begin end)
      ;; `add_buffer_overlay' (`buffer.c:684'): "if (! b->overlays)
      ;; b->overlays = itree_create (); ov->buffer = b;
      ;; itree_insert (b->overlays, ov->interval, begin, end);"
      ;;
      ;; The tree is made on the first overlay, as the C makes it.
      ;;--------------------------------------------------------------
      (unless (buffer-overlays-tree buffer)
        (set!buffer-overlays-tree buffer (itree-create)))
      (%set-overlay-buffer! overlay buffer)
      (itree-insert (buffer-overlays-tree buffer)
                    (overlay-interval overlay) begin end))

    (define (remove-buffer-overlay buffer overlay)
      ;; `remove_buffer_overlay' (`buffer.c:967'): "itree_remove
      ;; (ov->buffer->overlays, ov->interval); ov->buffer = NULL;".
      ;;--------------------------------------------------------------
      (itree-remove (buffer-overlays-tree buffer) (overlay-interval overlay))
      (%set-overlay-buffer! overlay #f))

    (define (drop-overlay overlay)
      ;; `drop_overlay' (`buffer.c:979'): "Mark OV as no longer associated
      ;; with its buffer." "if (! ov->buffer) return; if (!NILP
      ;; (ov->plist)) modify_overlay (ov->buffer, overlay_start (ov),
      ;; overlay_end (ov)); remove_buffer_overlay (ov->buffer, ov);"
      ;;--------------------------------------------------------------
      (let ((buffer (overlay-buffer overlay)))
        (when buffer
          (when (pair? (%overlay-properties overlay))
            (modify-overlay buffer (overlay-start overlay) (overlay-end overlay)))
          (remove-buffer-overlay buffer overlay))))

    (define (delete-all-overlays buffer)
      ;; `delete_all_overlays' (`buffer.c:992'): "Delete all overlays of B
      ;; and reset its overlay tree."
      ;;
      ;; "The general rule is that the tree cannot be modified from
      ;; within ITREE_FOREACH, but here we bend this rule a little
      ;; because we know that the POST_ORDER iterator will not need to
      ;; look at `node` again."
      ;;--------------------------------------------------------------
      (let ((tree (buffer-overlays-tree buffer)))
        (when tree
          (when (not (itree-empty-p tree))
            (let ((iter (itree-iterator-start
                         (make<itree-iterator> #f 0 0 0 'post-order)
                         tree *ptrdiff-min* *ptrdiff-max* 'post-order)))
              (let loop ((node (itree-iterator-next iter)))
                (when node
                  (modify-overlay buffer
                                  (itree-node-begin node)
                                  (itree-node-end node))
                  (%set-overlay-buffer! (itree-node-data node) #f)
                  (set!itree-node-parent node #f)
                  (set!itree-node-left node #f)
                  (set!itree-node-right node #f)
                  (loop (itree-iterator-next iter))))))
          (itree-clear tree))))

    (define (make-overlay beg end . rest)
      ;; GNU Emacs's `make-overlay' (`buffer.c:3647'): "Create a new
      ;; overlay with range BEG to END in BUFFER and return it. If
      ;; omitted, BUFFER defaults to the current buffer."
      ;;
      ;; "The fourth arg FRONT-ADVANCE, if non-nil, makes the marker for
      ;; the front of the overlay advance when text is inserted there
      ;; (which means the text *is not* included in the overlay). The
      ;; fifth arg REAR-ADVANCE ... (which means the text *is*
      ;; included)." Those are the node's two flags.
      ;;
      ;; **The range is clipped to the buffer**, as the C clips it:
      ;; "obeg = clip_to_bounds (BUF_BEG (b), XFIXNUM (beg), BUF_Z (b));
      ;; oend = clip_to_bounds (obeg, XFIXNUM (end), BUF_Z (b));". The
      ;; old version kept whatever was passed, so `(make-overlay 0 5)'
      ;; on a buffer whose first position is 1 made an overlay that began
      ;; outside the text - a departure Emacs does not have.
      ;;
      ;; **"BEG and END may be integers or markers."** The C's two
      ;; `MARKERP`-then-buffer tests and the `CHECK_FIXNUM_COERCE_MARKER`
      ;; pair are one call each through the marker seam - the first
      ;; caller to pass markers was `occur--highlight-occurrences`, whose
      ;; `make-overlay` got the two markers of an `occur-target` and died
      ;; in `min` with "Wrong type argument in position 1: #<marker>".
      ;;--------------------------------------------------------------
      (let* ((buffer (if (pair? rest) (or (car rest) (current-buffer))
                         (current-buffer)))
             (front-advance (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (rear-advance (and (pair? rest) (pair? (cdr rest))
                                (pair? (cddr rest)) (caddr rest))))
        ;; "if (! BUFFER_LIVE_P (b)) error ("Attempt to create overlay in
        ;; a dead buffer");" - and `BUFFER_LIVE_P` (`buffer.h:1143`) is
        ;; "the name is non-nil", not "it is in the buffer list".
        (unless (buffer-name buffer)
          (error "Attempt to create overlay in a dead buffer"))
        ;; "BEG and END may be integers or markers", and a marker in the
        ;; wrong buffer is refused before either is compared.
        (let* ((beg ((*check-fixnum-coerce-marker-function*) beg buffer))
               (end ((*check-fixnum-coerce-marker-function*) end buffer))
               ;; "if BEG is greater than END, swap them"
               (b (min beg end))
               (e (max beg end))
               (obeg (min (max b (buffer-beg buffer)) (buffer-z buffer)))
               (oend (min (max e obeg) (buffer-z buffer)))
               (overlay (build-overlay front-advance rear-advance '())))
          ;; "We don't need to redisplay the region covered by the
          ;; overlay, because the overlay has no properties at the
          ;; moment."
          (add-buffer-overlay! buffer overlay obeg oend)
          overlay)))

    (define (delete-overlay overlay)
      ;; GNU Emacs's `delete-overlay' (`buffer.c:3818'): "Delete the
      ;; overlay OVERLAY from its buffer."
      ;;
      ;; `Fdelete_overlay' is `drop_overlay' plus the before/after-string
      ;; redisplay note, which this tree has no display optimizations to
      ;; turn off. A deleted overlay is in no buffer, so `overlay-start'
      ;; answers nil from here on.
      ;;--------------------------------------------------------------
      (when (overlay-buffer overlay)
        (drop-overlay overlay))
      #f)

    (define (move-overlay overlay beg end . rest)
      ;; GNU Emacs's `move-overlay' (`buffer.c:3717'): "Move OVERLAY to
      ;; span the region from BEG to END. If BUFFER is omitted, leave
      ;; OVERLAY in the same buffer it inhabits now. If BUFFER is
      ;; omitted, and OVERLAY is in no buffer, put it in the current
      ;; buffer."
      ;;--------------------------------------------------------------
      (let* ((buffer (if (pair? rest) (or (car rest) (overlay-buffer overlay))
                         (overlay-buffer overlay)))
             (buffer (or buffer (current-buffer))))
        (unless (buffer-name buffer)
          (error "Attempt to move overlay to a dead buffer"))
        ;; "if BEG is greater than END, swap them", then clip both ends:
        ;; "n_beg = clip_to_bounds (BUF_BEG (b), XFIXNUM (beg), BUF_Z
        ;; (b)); n_end = clip_to_bounds (n_beg, XFIXNUM (end), BUF_Z
        ;; (b));".
        (let* ((beg ((*check-fixnum-coerce-marker-function*) beg buffer))
               (end ((*check-fixnum-coerce-marker-function*) end buffer))
               (b (min beg end))
               (e (max beg end))
               (n-beg (min (max b (buffer-beg buffer)) (buffer-z buffer)))
               (n-end (min (max e n-beg) (buffer-z buffer)))
               (old-buffer (overlay-buffer overlay))
               (o-beg (and old-buffer (overlay-start overlay)))
               (o-end (and old-buffer (overlay-end overlay))))
          (if (not (eq? buffer old-buffer))
              (begin
                (when old-buffer
                  (remove-buffer-overlay old-buffer overlay))
                (add-buffer-overlay! buffer overlay n-beg n-end))
              (itree-node-set-region (buffer-overlays-tree buffer)
                                     (overlay-interval overlay)
                                     n-beg n-end))
          ;; "If the overlay has changed buffers, do a thorough
          ;; redisplay" (`buffer.c:3779'): where it was, and where it is
          ;; going. Otherwise it is the range the overlay has just left,
          ;; or just enclosed.
          (let ((plist (%overlay-properties overlay)))
            (cond
             ((null? plist) #f) ; no props, so it does not affect display
             ((not (eq? buffer old-buffer))
              (when old-buffer (modify-overlay old-buffer o-beg o-end))
              (modify-overlay buffer n-beg n-end))
             ((= o-beg n-beg) (modify-overlay buffer o-end n-end))
             ((= o-end n-end) (modify-overlay buffer o-beg n-beg))
             (else (modify-overlay buffer
                                   (min o-beg n-beg) (max o-end n-end)))))
          ;; "Delete the overlay if it is empty after clipping and has
          ;; the evaporate property." The C's `drop_overlay' rather than
          ;; `Fdelete_overlay', and for the reason its comment gives: the
          ;; overlay is not consistently in its buffer at this point, and
          ;; most of the work is done already.
          (when (and (= n-beg n-end)
                     (overlay-get overlay 'evaporate))
            (drop-overlay overlay))
          overlay)))

    (define (copy-overlay overlay)
      ;; GNU Emacs's `copy-overlay' (`subr.el:4459'): "Return a copy of
      ;; overlay O."
      ;;
      ;; **Placement departure**: it is `subr.el`'s, but it is built from
      ;; the overlay primitives, which are this library's (`subr.scm` is
      ;; below them).
      ;;--------------------------------------------------------------
      (let ((copy (make-overlay (overlay-start overlay)
                                (overlay-end overlay)
                                (overlay-buffer overlay)
                                (overlay-front-advance overlay)
                                (overlay-rear-advance overlay))))
        (let loop ((props (overlay-properties overlay)))
          (cond ((not (pair? props)) #f)
                ((not (pair? (cdr props))) #f)
                (else
                 (overlay-put copy (car props) (cadr props))
                 (loop (cddr props)))))
        copy))

    (define (remove-overlays . args)
      ;; GNU Emacs's `remove-overlays' (`subr.el:4495'): "Remove overlays
      ;; between BEG and END that have property NAME with value VAL.
      ;; Overlays might be moved and/or split. If any targeted overlays
      ;; start before BEG, the overlays will be altered so that they end
      ;; at BEG.  Likewise, if the targeted overlays end after END, they
      ;; will be altered so that they start at END.  Overlays that start
      ;; at or after BEG and end before END will be removed completely.
      ;;
      ;; Empty overlays will be removed if they are at BEG, between BEG
      ;; and END, or at END provided END denotes the position at the end
      ;; of the buffer.
      ;;
      ;; BEG and END default respectively to the beginning and end of
      ;; the buffer.  Values are compared with `eq'."
      ;;
      ;; **Placement departure**: `subr.el`'s function, in the library
      ;; that owns the overlay primitives. The C's `save-excursion`
      ;; around the walk is not carried: nothing in it moves point.
      ;;--------------------------------------------------------------
      (let* ((n (length args))
             (beg (or (and (> n 0) (list-ref args 0))
                      (buffer-beg (current-buffer))))
             (end (or (and (> n 1) (list-ref args 1))
                      (buffer-z (current-buffer))))
             (name (and (> n 2) (list-ref args 2)))
             (val (and (> n 3) (list-ref args 3)))
             ;; "BEG and END may be integers or markers": `<` in the C
             ;; coerces them, so this function has to.
             (beg ((*check-fixnum-coerce-marker-function*) beg (current-buffer)))
             (end ((*check-fixnum-coerce-marker-function*) end (current-buffer))))
        (overlay-recenter end)
        (if (< end beg)
            (let ((tmp beg))
              (set! beg end)
              (set! end tmp)))
        (for-each
         (lambda (o)
           (when (eq? (overlay-get o name) val)
             ;; Either push this overlay outside beg...end, or split it
             ;; to exclude beg...end, or delete it entirely (if it is
             ;; contained in beg...end).
             (if (< (overlay-start o) beg)
                 (if (> (overlay-end o) end)
                     (begin
                       (move-overlay (copy-overlay o) (overlay-start o) beg)
                       (move-overlay o end (overlay-end o)))
                     (move-overlay o (overlay-start o) beg))
                 (if (> (overlay-end o) end)
                     (move-overlay o end (overlay-end o))
                     (delete-overlay o)))))
         (overlays-in beg end))))

    (define (overlays-in-1 buffer beg end empty trailing)
      ;; `overlays_in' (`buffer.c:3111'): the walk both `overlays-at' and
      ;; `overlays-in' are built on. Answers `(values OVERLAYS NEXT)',
      ;; NEXT being "the next position after POS where an overlay
      ;; starts" - the C's `*next_ptr', which `overlays-at' passes NULL
      ;; for and this answers anyway.
      ;;
      ;; BUFFER is the C's `current_buffer'; it is a parameter here
      ;; because the redisplay asks when there may be no current buffer
      ;; (see `overlay-current-buffer').
      ;;--------------------------------------------------------------
      (let* ((z (buffer-z buffer))
             (next z)
             ;; "Extend the search range if overlays beginning at Z are
             ;; wanted."
             (search-end (if (and (>= end z) (or empty trailing))
                             (+ z 1)
                             z))
             (result '()))
        (when (buffer-has-overlays? buffer)
          (let ((iter (itree-iterator-start
                       (make<itree-iterator> #f 0 0 0 'ascending)
                       (buffer-overlays-tree buffer)
                       beg search-end 'ascending)))
            (let loop ((node (itree-iterator-next iter)))
              (when node
                (let ((nbeg (itree-node-begin node))
                      (nend (itree-node-end node)))
                  (cond
                   ((> nbeg end)
                    ;; "next = min (next, node->begin); break;"
                    (set! next (min next nbeg)))
                   ((= nbeg end)
                    (set! next nbeg)
                    (cond
                     ;; "if ((! empty || end < Z) && beg < end) break;"
                     ((and (or (not empty) (< end z)) (< beg end)) #f)
                     ;; "if (empty && node->begin != node->end) continue;"
                     ((and empty (not (= nbeg nend)))
                      (loop (itree-iterator-next iter)))
                     ;; "if (! empty && node->begin == node->end) continue;"
                     ((and (not empty) (= nbeg nend))
                      (loop (itree-iterator-next iter)))
                     (else
                      (set! result (cons (itree-node-data node) result))
                      (loop (itree-iterator-next iter)))))
                   ((and (not empty) (= nbeg nend))
                    (loop (itree-iterator-next iter)))
                   (else
                    (set! result (cons (itree-node-data node) result))
                    (loop (itree-iterator-next iter)))))))))
        (values (reverse result) (if next next z))))

    (define (overlays-at pos . rest)
      ;; GNU Emacs's `overlays-at' (`buffer.c:3910'): "Return a list of
      ;; the overlays that contain the character at POS. If SORTED is
      ;; non-nil, then sort them by decreasing priority.
      ;;
      ;; Zero-length (a.k.a. "empty") overlays that start and stop at POS
      ;; are not included in the return value. Use `overlays-in' if empty
      ;; overlays are of interest."
      ;;
      ;; `overlays_at' is `overlays_in (pos, pos + 1, extend, ...,
      ;; false, true, next)'.
      ;;--------------------------------------------------------------
      (let* ((buffer (overlay-current-buffer))
             ;; "POSITION may be a marker": the C's
             ;; `CHECK_FIXNUM_COERCE_MARKER (pos)' (`buffer.c:3925'),
             ;; and the `+ 1' below is arithmetic, so it must come
             ;; first.
             (pos ((*check-fixnum-coerce-marker-function*) pos buffer)))
        (if (not (buffer-has-overlays? buffer))
            '()
            (let ((found (call-with-values
                             (lambda ()
                               (overlays-in-1 buffer pos (+ pos 1) #f #t))
                           (lambda (overlays next) overlays))))
              (if (and (pair? rest) (car rest))
                  ;; "the list should be in decreasing order of priority,
                  ;; so we reverse the list, because sort_overlays sorts
                  ;; in the increasing order of priority."
                  (reverse (sort found
                                 (lambda (a b)
                                   (< (%compare-overlays (%sortvec-item a)
                                                        (%sortvec-item b))
                                      0))))
                  found)))))

    (define (%sortvec-item overlay)
      ;; `make_sortvec_item' (`buffer.c:3315'): "This overlay is good and
      ;; counts: put it into sortvec."
      ;;
      ;; The item is `(OVERLAY BEG END PRIORITY SPRIORITY)' - the C's
      ;; `struct sortvec' without the window, there being no
      ;; window-specific overlays here.
      ;;--------------------------------------------------------------
      (let ((tem (overlay-get overlay 'priority)))
        (cond
         ((not tem)
          (list overlay (overlay-start overlay) (overlay-end overlay) 0 0))
         ((integer? tem)
          (list overlay (overlay-start overlay) (overlay-end overlay) tem 0))
         ((pair? tem)
          (list overlay (overlay-start overlay) (overlay-end overlay)
                (if (integer? (car tem)) (car tem) 0)
                (if (integer? (cdr tem)) (cdr tem) 0)))
         (else
          (list overlay (overlay-start overlay) (overlay-end overlay) 0 0)))))

    (define (%compare-overlays s1 s2)
      ;; `compare_overlays' (`buffer.c:3287'): "Return 1 if s1 should take
      ;; precedence, -1 if v2 should take precedence, and 0 if they're
      ;; equal." `sort_overlays' sorts in the increasing order of this.
      ;;
      ;; The C's last case breaks a tie by object address, to keep qsort
      ;; from being non-deterministic (bug#6830). Guile's `sort' is
      ;; stable, so equal items keep the order the tree handed them over
      ;; and the answer is deterministic without an invented ordering.
      ;;--------------------------------------------------------------
      (let ((p1 (list-ref s1 3)) (p2 (list-ref s2 3))
            (b1 (list-ref s1 1)) (b2 (list-ref s2 1))
            (e1 (list-ref s1 2)) (e2 (list-ref s2 2))
            (sp1 (list-ref s1 4)) (sp2 (list-ref s2 4)))
        (cond
         ((not (= p1 p2)) (if (< p1 p2) -1 1))
         ((< b1 b2) (if (and (< e1 e2) (> sp1 sp2)) 1 -1))
         ((> b1 b2) (if (and (> e1 e2) (< sp1 sp2)) -1 1))
         ((not (= e1 e2)) (if (< e2 e1) -1 1))
         ((not (= sp1 sp2)) (if (< sp1 sp2) -1 1))
         (else 0))))

    (define (overlays-in beg end)
      ;; GNU Emacs's `overlays-in' (`buffer.c:3956'): "Return a list of
      ;; the overlays that overlap the region BEG ... END. ... Empty
      ;; overlays do not contain any characters, so they are included in
      ;; the result if they are located at BEG, between BEG and END, or
      ;; at END provided END denotes the position at the end of the
      ;; buffer."
      ;;
      ;; `overlays_in (beg, end, 1, ..., true, false, NULL)' - EXTEND is
      ;; the C's vector-growth flag, which a list does not need.
      ;;--------------------------------------------------------------
      (let* ((buffer (overlay-current-buffer))
             ;; The C's two `CHECK_FIXNUM_COERCE_MARKER' calls
             ;; (`buffer.c:3979').
             (beg ((*check-fixnum-coerce-marker-function*) beg buffer))
             (end ((*check-fixnum-coerce-marker-function*) end buffer)))
        (if (not (buffer-has-overlays? buffer))
            '()
            (call-with-values
                (lambda () (overlays-in-1 buffer beg end #t #f))
              (lambda (overlays next) overlays)))))

    (define (next-overlay-change pos)
      ;; GNU Emacs's `next_overlay_change' (`buffer.c:3181'): "Return the
      ;; next position after POS where an overlay starts or ends."
      ;;--------------------------------------------------------------
      (let* ((buffer (current-buffer))
             ;; `CHECK_FIXNUM_COERCE_MARKER (pos)' - `buffer.c:4006'
             ;; and `:4022'.
             (pos ((*check-fixnum-coerce-marker-function*) pos buffer)))
        (if (not (buffer-has-overlays? buffer))
            (buffer-z buffer)
            (let ((next (buffer-z buffer)))
              (let ((iter (itree-iterator-start
                           (make<itree-iterator> #f 0 0 0 'ascending)
                           (buffer-overlays-tree buffer)
                           pos next 'ascending)))
                (let loop ((node (itree-iterator-next iter)))
                  (when node
                    (let ((nbeg (itree-node-begin node))
                          (nend (itree-node-end node)))
                      (cond
                       ((> nbeg pos)
                        ;; "If we reach this branch, node->begin must be
                        ;; the least upper bound of pos, because the
                        ;; search is limited to [pos,next)."
                        (set! next nbeg))
                       (else
                        (when (and (< nbeg nend) (< nend next))
                          (set! next nend)
                          (itree-iterator-narrow iter pos next))
                        (loop (itree-iterator-next iter))))))))
              next))))

    (define (previous-overlay-change pos)
      ;; GNU Emacs's `previous_overlay_change' (`buffer.c:3207'): "Return
      ;; the previous position before POS where an overlay starts or
      ;; ends."
      ;;--------------------------------------------------------------
      (let* ((buffer (current-buffer))
             ;; `CHECK_FIXNUM_COERCE_MARKER (pos)' - `buffer.c:4006'
             ;; and `:4022'.
             (pos ((*check-fixnum-coerce-marker-function*) pos buffer)))
        (if (not (buffer-has-overlays? buffer))
            (buffer-beg buffer)
            (let ((prev (buffer-beg buffer)))
              (let ((iter (itree-iterator-start
                           (make<itree-iterator> #f 0 0 0 'descending)
                           (buffer-overlays-tree buffer)
                           prev pos 'descending)))
                (let loop ((node (itree-iterator-next iter)))
                  (when node
                    (if (< (itree-node-end node) pos)
                        (set! prev (itree-node-end node))
                        (set! prev (max prev (itree-node-begin node))))
                    (itree-iterator-narrow iter prev pos)
                    (loop (itree-iterator-next iter)))))
              prev))))

    (define (overlay-lists)
      ;; GNU Emacs's `overlay-lists' (`buffer.c:4033'): "Return a list
      ;; giving all the overlays of the current buffer. For backward
      ;; compatibility, the value is actually a list that holds another
      ;; list; the overlays are in the inner list."
      ;;
      ;; The C iterates DESCENDING and conses, which leaves the inner
      ;; list ascending; `buffer-overlays' is already that.
      ;;--------------------------------------------------------------
      (list (buffer-overlays (overlay-current-buffer))))

    (define (overlay-recenter pos)
      ;; GNU Emacs's `overlay-recenter' (`buffer.c:4051'): "Since Emacs
      ;; 29.1, this function is a no-op, because the implementation of
      ;; overlays changed and their lookup is now fast regardless of
      ;; their position in the buffer."
      ;;
      ;; It stays because ported Lisp calls it - `simple.el:1431' and
      ;; `subr.el:4514' still do, vestigially.
      ;;--------------------------------------------------------------
      #f)

    (define (adjust-overlays-for-insert pos length before-markers)
      ;; `adjust_overlays_for_insert' (`buffer.c:3576'): "itree_insert_gap
      ;; (current_buffer->overlays, pos, length, before_markers)". The
      ;; C's other branch handles indirect buffers; there are none here.
      ;;--------------------------------------------------------------
      (itree-insert-gap (buffer-overlays-tree (current-buffer))
                        pos length before-markers))

    (define (adjust-overlays-for-delete pos length)
      ;; `adjust_overlays_for_delete' (`buffer.c:3622') and its
      ;; `-in-buffer' half (`:3595'): contract the tree, then delete every
      ;; empty overlay at POS whose `evaporate' property is set.
      ;;
      ;; "Ideally, the evaporate check would be done directly within
      ;; `itree_delete_gap`, but that code isn't supposed to know about
      ;; overlays, only about `itree_node`s, so it would break an
      ;; abstraction boundary."
      ;;--------------------------------------------------------------
      (let ((buffer (current-buffer)))
        (let ((tree (buffer-overlays-tree buffer)))
          (itree-delete-gap tree pos length)
          (when (and tree (not (itree-empty-p tree)))
            (let ((hit-list '()))
              (let ((iter (itree-iterator-start
                           (make<itree-iterator> #f 0 0 0 'ascending)
                           tree pos pos 'ascending)))
                (let loop ((node (itree-iterator-next iter)))
                  (when node
                    (when (and (= (itree-node-end node) pos)
                               (= (itree-node-begin node) pos)
                               (overlay-get (itree-node-data node)
                                            'evaporate))
                      (set! hit-list
                            (cons (itree-node-data node) hit-list)))
                    (loop (itree-iterator-next iter)))))
              (for-each delete-overlay hit-list))))))
    (define buffer-slots-table
      ;; The table of side slots. One table rather than a slot per fact,
      ;; so that a buffer-local variable can be any name a ported Elisp
      ;; sets, which is what `setq-local' needs.
      ;;--------------------------------------------------------------
      (make-weak-key-hash-table))
    (define variable-aliases-table
      ;; GNU Emacs's variable aliases (`defvaralias`, `eval.c:631`).
      ;; A variable is a buffer slot keyed by name here, so an alias is
      ;; one more name for the same slot; both of this library's
      ;; accessors resolve it, as `buffer_local_value` goes through
      ;; `indirect_variable`.  The parameters (the tree's dynamic
      ;; variables) are aliased by sharing the object instead - see
      ;; `define-obsolete-variable-alias`.
      ;;--------------------------------------------------------------
      (make-hash-table))

    (define (variable-alias symbol)
      ;; The variable at the end of SYMBOL's alias chain, or SYMBOL.
      ;; `defvaralias` refuses to make one, so the walk terminates; the
      ;; seen list is a guard for a registry written by hand.
      (let loop ((s symbol) (seen '()))
        (let ((next (hashq-ref variable-aliases-table s #f)))
          (if (or (not next) (memq next seen))
              s
              (loop next (cons s seen))))))

    (define (set-variable-alias! new-alias base-variable)
      ;; GNU Emacs's `defvaralias` (`eval.c:631'): "Make NEW-ALIAS a
      ;; variable alias for symbol BASE-VARIABLE. ... The return value
      ;; is BASE-VARIABLE."  The C's boundp/message machinery is not
      ;; carried; the chain is checked for a loop.
      (let ((s base-variable))
        (let loop ()
          (if (eq? s new-alias)
              (error "Cyclic variable indirection: ~a" base-variable)
              (let ((next (hashq-ref variable-aliases-table s #f)))
                (when next (set! s next) (loop))))))
      (hashq-set! variable-aliases-table new-alias base-variable)
      base-variable)

    (define buffer-local-value
      ;; The buffer-local value of KEY in BUFFER, or the optional default:
      ;; GNU Emacs's `buffer-local-value', which reads a named
      ;; buffer-local variable. A key is any value, compared by identity -
      ;; a symbol for a ported Elisp variable, and this library's own
      ;; slots below are keys of its own.
      ;;
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** The optional argument is a `case-lambda` clause
      ;; so a lookup with a default does not allocate a rest list; the
      ;; redisplay and mode-line key call this many times a keystroke.
      ;;--------------------------------------------------------------
      (case-lambda
       ((buffer key)
        (let* ((slots (hashq-ref buffer-slots-table buffer '()))
               (entry (assq (variable-alias key) slots)))
          (if entry (cdr entry) #f)))
       ((buffer key default)
        (let* ((slots (hashq-ref buffer-slots-table buffer '()))
               (entry (assq (variable-alias key) slots)))
          (if entry (cdr entry) default)))
       ((buffer key default . more)
        (let* ((slots (hashq-ref buffer-slots-table buffer '()))
               (entry (assq (variable-alias key) slots)))
          (if entry (cdr entry) default)))))
    (define (buffer-local-variables . rest)
      ;; GNU Emacs's `buffer-local-variables' (`buffer.c:1485'): "Return
      ;; an alist of variables that are buffer-local in BUFFER. Most
      ;; elements look like (SYMBOL . VALUE)."
      ;;
      ;; In this tree the buffer-local variables are the buffer's slot
      ;; alist; structured slots are not symbols, and only the symbol-keyed
      ;; entries a ported Elisp reads and writes are Elisp's buffer-local
      ;; variables. Returning fresh conses matches Emacs's "storing new
      ;; VALUEs in these elements doesn't change the variables".
      ;;--------------------------------------------------------------
      (let ((buffer (or (and (pair? rest) (car rest)) (current-buffer))))
        (if (not buffer)
            '()
            (map (lambda (cell) (cons (car cell) (cdr cell)))
                 (hashq-ref buffer-slots-table buffer '())))))

    (define (set-buffer-local-value! buffer key value)
      ;; Make KEY locally VALUE in BUFFER: GNU Emacs's `setq-local' and the
      ;; `make-local-variable' beneath it.
      ;;--------------------------------------------------------------
      (let* ((key (variable-alias key))
             (slots (hashq-ref buffer-slots-table buffer '())))
        (hashq-set! buffer-slots-table buffer
                         (cons (cons key value)
                               (let loop ((rest slots))
                                 (cond ((null? rest) '())
                                       ((eq? (caar rest) key) (loop (cdr rest)))
                                       (else (cons (car rest)
                                                   (loop (cdr rest))))))))
        value))
    (define (kill-local-variable symbol)
      ;; GNU Emacs's `kill-local-variable' (`data.c:1849'): "Make VARIABLE
      ;; have no buffer-local binding in the current buffer's buffer-local
      ;; bindings." The next read falls back to the default the reader is
      ;; given, which is what the variable's global value is there.
      ;;
      ;; `make-local-variable' and `kill-local-variable' are the pair that
      ;; turns a local binding on and off; a buffer-local store keyed by
      ;; name has nothing to make - a slot is local the moment it is
      ;; written - so only the second half has anything to do.
      ;;--------------------------------------------------------------
      (let ((buffer (current-buffer))
            (symbol (variable-alias symbol)))
        (when buffer
          (hashq-set! buffer-slots-table buffer
                      (let loop ((rest (hashq-ref buffer-slots-table buffer '())))
                        (cond ((null? rest) '())
                              ((eq? (caar rest) symbol) (loop (cdr rest)))
                              (else (cons (car rest) (loop (cdr rest))))))))
        #f))
    (define local-variable-p
      ;; GNU Emacs's `local-variable-p' (`data.c:2416'): "Non-nil if
      ;; VARIABLE has a local binding in buffer BUFFER. BUFFER defaults
      ;; to the current buffer."
      ;;
      ;; `data.c`'s, but it belongs beside the store: it is the query
      ;; `kill-local-variable` (and `buffer-local-boundp`) are the
      ;; other halves of, and **`isearch-mode` is its first caller** -
      ;; "if a local value of `tool-bar-map` exists, save it, then set
      ;; the buffer-local value to the isearch map" (`isearch.el:1309`).
      ;; Without it a search could not tell its own local map from one
      ;; the buffer already had, and would leave a local binding behind
      ;; after every search.
      ;;
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed clauses avoid a rest list per call.
      ;;--------------------------------------------------------------
      (case-lambda
       ((variable)
        (let ((buffer (current-buffer)))
          (and buffer
               (pair? (assq variable (hashq-ref buffer-slots-table buffer '())))
               #t)))
       ((variable buffer)
        (let ((buffer (or buffer (current-buffer))))
          (and buffer
               (pair? (assq variable (hashq-ref buffer-slots-table buffer '())))
               #t)))
       ((variable buffer . more)
        (let ((buffer (or buffer (current-buffer))))
          (and buffer
               (pair? (assq variable (hashq-ref buffer-slots-table buffer '())))
               #t)))))

    (define (hook-value hook)
      ;; The list of functions a hook will run - what `run_hooks' reads
      ;; from a hook variable (`eval.c:2999', `find_symbol_value').
      ;;
      ;; **A hook is a parameter here and its buffer-local half is a
      ;; buffer slot keyed by that parameter**, so the two have to be
      ;; merged by hand: Emacs has one binding, and its buffer-local
      ;; value *is* the value. `add-hook' with LOCAL writes the slot; the
      ;; runners in `insdel.scm', `keyboard.scm' and `frame.scm' read it
      ;; through here.
      ;;
      ;; **A `#t' in the local list is not a function** - it means "run
      ;; the global value here", which is what `add-hook''s LOCAL arm
      ;; seats (`subr.el:2330'). `run_hook_with_args' ignores a `t' that
      ;; occurs in the global value itself, to avoid an endless loop, and
      ;; so does this.
      ;;--------------------------------------------------------------
      (let* ((buffer (current-buffer))
             (local (and buffer
                         (local-variable-p hook buffer)
                         (buffer-local-value buffer hook))))
        (if (not local)
            (hook)
            (let ((global (hook)))
              (let loop ((rest (if (procedure? local) (list local) local))
                         (acc '()))
                (cond ((null? rest) (reverse acc))
                      ((eq? (car rest) #t)
                       (loop (cdr rest)
                             (let g ((gs (if (procedure? global)
                                             (list global)
                                             global))
                                     (a acc))
                               (cond ((null? gs) a)
                                     ((eq? (car gs) #t) (g (cdr gs) a))
                                     (else (g (cdr gs) (cons (car gs) a)))))))
                      (else (loop (cdr rest) (cons (car rest) acc)))))))))

    (define (call-with-buffer-local variable value thunk)
      ;; Run THUNK with VARIABLE's *buffer-local* value bound to VALUE,
      ;; restoring the buffer's previous state on the way out - GNU
      ;; Emacs's `let' of a buffer-local variable, which `specbind' saves
      ;; and restores as the buffer's value. There is no Scheme `let'
      ;; that can do this (a `parameterize' binds the global), so the
      ;; dynamic binding of a buffer-local variable is this call.
      ;;
      ;; **Killing the slot is part of the restore**: if the buffer had no
      ;; local value before, setting it back to the default would leave a
      ;; local binding behind and pin the default for ever, which is the
      ;; leak `local-variable-p' exists to tell apart.
      ;;--------------------------------------------------------------
      (let* ((buffer (current-buffer))
             (had (local-variable-p variable buffer))
             (saved (and had (buffer-local-value buffer variable))))
        (set-buffer-local-value! buffer variable value)
        (dynamic-wind
         (lambda () #f)
         thunk
         (lambda ()
           (if had
               (set-buffer-local-value! buffer variable saved)
               (kill-local-variable variable))))))

    (define (use-local-map keymap)
      ;; GNU Emacs's `use-local-map' (keymap.c:1900): "Select KEYMAP as
      ;; the current local keymap. If KEYMAP is nil, that means no local
      ;; keymap."
      ;;
      ;; keymap.c's, but here: `keymap.c' cannot see a buffer in this
      ;; tree - `(schemacs keymap)' is imported by `frame.c', and
      ;; `buffer.c' by that - so the two functions that read and write
      ;; the buffer's own keymap slot live with the slot.
      ;;--------------------------------------------------------------
      (set!buffer-local-keymap (current-buffer) keymap))
    (define (current-local-map)
      ;; GNU Emacs's `current-local-map' (keymap.c): "Return current
      ;; buffer's local map, or nil if there is none." keymap.c's, and
      ;; here for the reason `use-local-map' is.
      ;;--------------------------------------------------------------
      (buffer-local-keymap (current-buffer)))
    (define (buffer-local-keymap buffer)
      ;; The buffer's own keymap, or false: GNU Emacs's `current-local-map'
      ;; for a buffer that is not current, and its `BVAR (buf, keymap)'
      ;; underneath. `(schemacs keyboard)' looks a key sequence up
      ;; in this map first and the global map after it.
      ;;--------------------------------------------------------------
      (buffer-local-value buffer 'buffer-local-keymap #f))
    (define (set!buffer-local-keymap buffer keymap)
      ;; Give BUFFER its own keymap: GNU Emacs's `use-local-map'.
      ;;--------------------------------------------------------------
      (set-buffer-local-value! buffer 'buffer-local-keymap keymap))
    (define (default-directory)
      ;; The directory a bare file name is relative to: GNU Emacs's
      ;; `default-directory', which is a buffer-local variable - each
      ;; buffer has its own, so two windows showing two files in two
      ;; directories prompt from the one each is in. `find-file' sets it
      ;; on the buffer it visits, as Emacs's does.
      ;;
      ;; Its *default* - what it answers with when the buffer has not
      ;; been given one, and when there is no current buffer at all - is
      ;; the process's own directory, which is Emacs's global value of
      ;; the variable. The no-buffer case matters: `find-file' expands
      ;; the name it is given against this, so a `find-file' called with
      ;; nothing current - from a script, or a test - failed on the way
      ;; to reading the file at all.
      ;;--------------------------------------------------------------
      ;;
      ;; `(current-buffer)' with one guard: it falls back to the frame's
      ;; selected window, and with no frame there - which is what a
      ;; `find-file' called from a script or a test has - there is
      ;; nothing to ask, so the answer is the process's directory rather
      ;; than an error on the way to reading the file.
      ;;--------------------------------------------------------------
      (let ((buffer (or (*current-buffer*)
                        ((*current-editor-function*)))))
        (or (and buffer (buffer-default-directory buffer))
            (string-append (getcwd) "/"))))
    (define *change-major-mode-hook* (make-parameter '()))
    ;; ^ GNU Emacs's `change-major-mode-hook' (`buffer.c'): "Normal hook
    ;; run before changing the major mode, when otherwise a new major
    ;; mode would be installed. ... `kill-all-local-variables' runs it."
    ;; It is what a mode puts its clean-up in.
    (define (major-mode . args)
      ;; GNU Emacs's `major-mode' (`buffer.c':5230): "Symbol for current
      ;; buffer's major mode. The default value (normally
      ;; `fundamental-mode') affects new buffers."
      ;;
      ;; A buffer-local *variable* in Emacs; a slot of the buffer here,
      ;; read through the same store `buffer-local-value' reads. The
      ;; optional argument is the buffer, and without one the current
      ;; buffer is asked - and a buffer never given one answers
      ;; `fundamental-mode', which is Emacs's default.
      ;;--------------------------------------------------------------
      (let ((buffer (if (pair? args) (car args) (current-buffer))))
        (buffer-local-value buffer 'major-mode 'fundamental-mode)))
    (define (set!major-mode value . args)
      ;; What `(setq major-mode MODE)' does in a buffer.
      ;;--------------------------------------------------------------
      (set-buffer-local-value! (if (pair? args) (car args) (current-buffer))
                               'major-mode value))
    (define mode-name
      ;; GNU Emacs's `mode-name' (`buffer.c':5243): "Pretty name of
      ;; current buffer's major mode. Usually a string, but can use any
      ;; of the constructs for `mode-line-format'."
      ;;
      ;; A fresh buffer answers "Fundamental", which is what Emacs shows
      ;; for one: `fundamental-mode' is the mode a buffer starts in and
      ;; this is the name it gives itself.
      ;;
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** The common one-argument call has a fixed clause.
      ;;--------------------------------------------------------------
      (case-lambda
       ((buffer) (buffer-local-value buffer 'mode-name "Fundamental"))
       (args
        (buffer-local-value (if (pair? args) (car args) (current-buffer))
                            'mode-name "Fundamental"))))
    (define (set!mode-name value . args)
      ;; What `(setq mode-name NAME)' does in a buffer.
      ;;--------------------------------------------------------------
      (set-buffer-local-value! (if (pair? args) (car args) (current-buffer))
                               'mode-name value))
    (define *permanent-local-variables*
      ;; The variables `kill-all-local-variables' does not reset, because
      ;; they have no default value to reset *to*: the C's
      ;; `init_buffer_once' marks them -1 in `buffer_local_flags', and
      ;; `bindings.el:1058' writes the same list down as the
      ;; `permanent-local' property.
      ;;
      ;; This tree has as slots only the ones it uses. `buffer-read-only'
      ;; is a field of the buffer here and not a slot, so it needs no
      ;; entry; `buffer-undo-list' is the engine's.
      ;;--------------------------------------------------------------
      '(default-directory buffer-file-name mark-active truncate-lines
        buffer-file-coding-system))
    (define (kill-all-local-variables . args)
      ;; GNU Emacs's `kill-all-local-variables' (`buffer.c':3019):
      ;; "Switch to Fundamental mode by killing current buffer's local
      ;; variables. Most local variable bindings are eliminated so that
      ;; the default values become effective once more. Also, ... the
      ;; local keymap is set to nil ... This function also forces
      ;; redisplay of the mode line. Every function to select a new
      ;; major mode starts by calling this function. ... The first thing
      ;; this function does is run the normal hook
      ;; `change-major-mode-hook'."
      ;;
      ;; "As a special exception, local variables whose names have a
      ;; non-nil `permanent-local' property are not eliminated by this
      ;; function." A slot's key is any value and `get` takes any value,
      ;; so `(put KEY 'permanent-local t)` is how a variable says so -
      ;; which is what help-mode.el does with `(put 'help-xref-stack
      ;; 'permanent-local t)`, and why re-running a major mode (as
      ;; `help-setup-xref` does) keeps the xref stacks. The C's
      ;; KILL-PERMANENT argument has nothing to say (nothing passes it).
      ;;--------------------------------------------------------------
      ((*run-hooks-function*) (*change-major-mode-hook*))
      (let ((buffer (if (pair? args) (car args) (current-buffer))))
        ;; "Actually eliminate all local bindings of this buffer" - except
        ;; the ones the C never had in its locals list to begin with. Those
        ;; are `init_buffer_once''s `buffer_local_flags' set to -1
        ;; (`bset_directory', `bset_filename', `bset_read_only',
        ;; `bset_mark_active', `bset_truncate_lines' and the rest), and
        ;; `bindings.el:1058' spells the same list out: "These per-buffer
        ;; variables are never reset by `kill-all-local-variables', because
        ;; they have no default value." `default-directory' is the one that
        ;; matters most - a major mode that reset it would send every bare
        ;; file name to the process's directory - and it is why
        ;; `dired-advertise', which runs from a mode, read the wrong
        ;; directory until this preserved it.
        (hashq-set!
         buffer-slots-table buffer
         (let loop ((slots (hashq-ref buffer-slots-table buffer '()))
                    (kept '()))
           (cond ((null? slots) kept)
                 ((or (memq (caar slots) *permanent-local-variables*)
                      (get (caar slots) 'permanent-local))
                  (loop (cdr slots) (cons (car slots) kept)))
                 (else (loop (cdr slots) kept)))))
        (set!buffer-local-keymap buffer #f))
      ;; The C ends by asking for the mode line to be redrawn
      ;; (`bset_update_mode_line'), because every major mode command calls
      ;; this and the mode name it shows has just gone. There is nothing
      ;; to ask here: this editor redraws after every command, so the
      ;; mode line is drawn again before anything can be seen.
      #t)
    (define (buffer-default-directory buffer . args)
      ;; The directory BUFFER's relative file names are relative to: GNU
      ;; Emacs's `default-directory', which is a buffer-local variable, so
      ;; it is a slot here. The optional argument is the buffer, and
      ;; without one the current buffer is asked.
      ;;
      ;; `(schemacs files)''s `DEFAULT-DIRECTORY' still answers from
      ;; the *frame*'s file path rather than from the buffer, which is a
      ;; deviation: two windows showing two files have one answer between
      ;; them. It moves here when the file commands are next worked on.
      ;;--------------------------------------------------------------
      (let ((buffer (if (pair? args) (car args) (current-buffer))))
        (buffer-local-value buffer 'default-directory #f)))
    (define (set!buffer-default-directory buffer directory)
      ;; What `(setq default-directory DIRECTORY)' does in a buffer.
      ;;--------------------------------------------------------------
      (set-buffer-local-value! buffer 'default-directory directory))
    ;;----------------------------------------------------------------
    ;; The flags and the file name, which are the engine's
    ;;
    ;; Emacs has these as `buffer.c' primitives over fields of the struct;
    ;; the fields are the engine's here, so these are the names Emacs's
    ;; Elisp calls - `buffer-modified-p' - over the engine's accessors,
    ;; which are spelled the way the rest of this tree spells them.
    (define (erase-buffer)
      ;; GNU Emacs's `erase-buffer' (buffer.c:2472): "Delete the entire
      ;; contents of the current buffer. Any narrowing restriction in
      ;; effect is removed, so the buffer is truly empty after this."
      ;; The read-only check is the `*' of its interactive spec, which
      ;; `barf-if-buffer-read-only' makes - the same function
      ;; `prepare_to_modify_buffer_1` calls before any change. The
      ;; `save_length' is nothing - no auto saving machinery.
      ;;--------------------------------------------------------------
      (barf-if-buffer-read-only)
      (let* ((ed (current-buffer))
             (beg (buffer-text-base (text-editor-text ed)))
             (z (buffer-text-z (text-editor-text ed))))
        ;; The C's order is `labeled_restrictions_remove_in_current_buffer
        ;; (); Fwiden (); del_range (BEG, Z);' - the labels go *first*,
        ;; because with one in effect `Fwiden' means "widen to the label's
        ;; bounds", not to the whole text. `widen` is `editfns.scm`'s and
        ;; this library is below it, so the two bound-writes are here and
        ;; the label stack is reached through the seam.
        ((*labeled-restrictions-remove-function*) ed)
        (set!buffer-begv ed beg)
        (set!buffer-zv ed z)
        ((*del-range-function*) beg z))
      #f)
    (define *inhibit-modification-hooks* (make-parameter #f))
    ;; ^ GNU Emacs's `inhibit-modification-hooks` (`insdel.c:2575`): this
    ;;   is read by both `insdel.c` and `buffer.c`, so it lives here (the
    ;;   lower library); `insdel.scm` imports and re-exports it.

    (define *lock-file-function* (make-parameter (lambda (filename) #f)))
    (define *unlock-file-function* (make-parameter (lambda (filename) #f)))
    ;; ^ The seams `restore-buffer-modified-p` and
    ;;   `prepare-to-modify-buffer-1` use to call `filelock.c`'s
    ;;   `lock_file`/`unlock_file`; `filelock.scm` installs them.

    (define (set-buffer-modified-p flag)
      ;; GNU Emacs's `set-buffer-modified-p' (buffer.c:1549): "Mark
      ;; current buffer as modified or unmodified according to FLAG."
      ;;
      ;; FLAG is the *only* argument - the C's DEFUN is `1, 1, 0' and it
      ;; acts on the current buffer. The C is two calls, and this is the
      ;; first of them:
      ;;
      ;;     Frestore_buffer_modified_p (flag);
      ;;     return Fforce_mode_line_update (Qnil);
      ;;
      ;; The mode line half is this tree's redisplay's business, so what
      ;; is left is `restore-buffer-modified-p'.
      ;;--------------------------------------------------------------
      (restore-buffer-modified-p flag))
    (define (restore-buffer-modified-p flag)
      ;; GNU Emacs's `restore-buffer-modified-p' (buffer.c:1576): "Like
      ;; `set-buffer-modified-p', but doesn't redisplay buffer's mode
      ;; line. A nil FLAG means to mark the buffer as unmodified."
      ;;
      ;; The arithmetic is all in terms of the two counters rather than a
      ;; flag. Marking a buffer modified *raises* `MODIFF' when
      ;; `SAVE_MODIFF' has caught up with it, so that the comparison comes
      ;; out true again - which is how "modified" is said of a buffer
      ;; whose text never changed. `modiff_incr' answers the *old* count,
      ;; so `SAVE_MODIFF' is left one below, not equal.
      ;;
      ;; The C also locks or unlocks the file the buffer visits, which
      ;; needs file locking - not ported. It returns FLAG.
      ;;
      ;; **No undo entry is recorded**, which is Emacs's behaviour and is
      ;; worth stating because it is not obvious: measured,
      ;; `(set-buffer-modified-p nil)' and `(set-buffer-modified-p t)'
      ;; both leave `buffer-undo-list' exactly as it was. The C calls
      ;; `record_first_change' from the *change* paths - `insdel.c:2090',
      ;; `textprop.c:89', `undo.c:65' - and from nothing here. The
      ;; `(t . TIME)' mark is made by `%record-point' (`record_insert`
      ;; and `record_delete` call it), before
      ;; a change to an unmodified buffer.
      ;;
      ;; **It does not touch the visited file's modtime either**, which
      ;; is the other half of the same point: `SAVE_MODIFF' is the
      ;; buffer's own record of what it last agreed with, and only
      ;; `visited-file-modtime' records what the *file* was. Saving a
      ;; buffer sets both, but through different doors - the write
      ;; updates `modtime' and this sets `SAVE_MODIFF' - and something
      ;; that marks a buffer unmodified without writing the file (a
      ;; revert, a programmatic clear) leaves `modtime' alone, as Emacs
      ;; does.
      ;;--------------------------------------------------------------
      (let* ((ed (current-buffer))
             (base (or (%buffer-base-buffer ed) ed))
             (fn (text-editor-file-name base))
             (modiff (buffer-modified-tick ed))
             (already (< (text-editor-save-modiff ed) modiff)))
        ;; If buffer becoming modified, lock the file.  If buffer becoming
        ;; unmodified, unlock the file.
        (unless (*inhibit-modification-hooks*)
          (when fn
            (if (and (not already) flag)
                ((*lock-file-function*) fn)
                (and already (not flag)
                     ((*unlock-file-function*) fn)))))
        (if (not flag)
            (set!text-editor-save-modiff ed modiff)
            (when (>= (text-editor-save-modiff ed) modiff)
              (set!text-editor-save-modiff ed modiff)
              (%text-editor-incr-modiff! ed 0)))
        flag))
    (define (buffer-file-name . args)
      ;; The file BUFFER visits, or false: GNU Emacs's `buffer-file-name'
      ;; (`buffer.c:5837'), whose argument is optional - "Return the name
      ;; of file BUFFER is visiting, or nil if no file is being visited.
      ;; No argument or nil means the current buffer."
      ;;
      ;; It took the buffer as a required argument until now, which is a
      ;; departure the compiler found in `omarchy-terminal-at-cwd': an
      ;; Emacs function called the Emacs way does not pass one.
      ;;--------------------------------------------------------------
      (let ((buffer (and (pair? args) (car args))))
        (text-editor-file-name (or buffer (current-buffer)))))
    (define (set!buffer-file-name buffer path)
      ;; Make BUFFER visit PATH: GNU Emacs's `set-visited-file-name' ends
      ;; here. Emacs also renames the buffer after the file and marks it
      ;; unmodified when the name is set from a file; that is
      ;; `set-visited-file-name''s job, above this.
      ;;--------------------------------------------------------------
      (set!text-editor-file-name buffer path))
    ;;----------------------------------------------------------------
    ;; The buffer record - GNU Emacs's `struct buffer'
    ;;------------------------------------------------------------------
    ;;
    ;; **This is `buffer.h`'s struct, and it is here because it is
    ;; `buffer.c`'s.** It used to be in `(schemacs editor engine)`,
    ;; which is not a file Emacs has - and the engine is built on
    ;; this library now, not the other way round, which is what lets
    ;; `buffer.c`'s own functions work on it.
    ;;
    ;; The one thing it cannot reach is `marker.c`'s constructor:
    ;; `allocate_buffer` makes the mark with `Fmake_marker`
    ;; (`buffer.c:672`), and marker.c is built on this library for
    ;; the same reason it is built on Emacs's buffer.c - a marker is
    ;; added to a buffer's chain, and that chain is a field here. So
    ;; `*make-marker-function*` is a seam, installed by the library
    ;; that has the constructor.
    ;;--------------------------------------------------------------
    ;; GNU Emacs's two sentinel modification times (`buffer.h:314').
    ;; They are not times at all but the two answers a buffer's recorded
    ;; visited-file time can give that no `struct timespec' can hold:
    ;; "no time is known" for a buffer that visits nothing, and "the
    ;; file is not there" for one whose file has been removed.
    ;; `buffer-visited-file-modtime' (`fileio.c:6157') turns them into
    ;; the 0 and -1 the Lisp interface documents.
    ;;--------------------------------------------------------------
    (define %unknown-modtime-nsecs -2)
    (define %nonexistent-modtime-nsecs -1)

    (define-record-type <buffer>
      (make<buffer>
       text  newline-cache  %pt  %begv  %zv  clip-changed
       undo
       save-modiff  modtime  modtime-size  cache-long-scans  read-only  mark
       overlays
       name  file-name
       pt-marker  begv-marker  zv-marker
       base-buffer
       )
      bufferp
      (newline-cache %text-editor-newline-cache
                     set!%text-editor-newline-cache)
      ;; ^ GNU Emacs's `buf->newline_cache' (`buffer.h:696'), the
      ;; `region-cache' that remembers which stretches of the buffer have
      ;; been searched and found to hold no line break. False until
      ;; `find-newline' first wants it, which is when the C makes one
      ;; too (`search.c:640') - a buffer whose lines are never searched
      ;; never pays for it.
      (text       text-editor-text          set!text-editor-text)
      ;; ^ The buffer's text - a `(schemacs buffer-text)', which
      ;; is GNU Emacs's `struct buffer_text': the characters, the gap
      ;; and where the gap is. There is ONE of these where there used to
      ;; be four - a gap buffer of `<text-line>' records, a separate
      ;; line editor, a CDF indexing the lines, and a hand-maintained
      ;; character count. None of the four has a counterpart in Emacs;
      ;; the text is one sequence of characters there and it is one
      ;; here.
      (%pt        %buffer-pt         set!%buffer-pt)
      ;; ^ ... and beside it `BUF_BEGV' and `BUF_ZV', the *accessible*
      ;; portion: GNU Emacs's `b->begv' and `b->zv' (`buffer.h:1054'),
      ;; set by `narrow-to-region' and put back by `widen'. `point-min'
      ;; and `point-max' answer these, `goto-char' clips to them, and
      ;; every insertion and deletion moves ZV with Z (`insdel.c:935`) -
      ;; what is *outside* is invisible and untouchable, not deleted.
      (%begv      %buffer-begv        set!%buffer-begv)
      (%zv        %buffer-zv          set!%buffer-zv)
      (clip-changed buffer-clip-changed set!buffer-clip-changed)
      ;; ^ GNU Emacs's `b->clip_changed' (`buffer.h:705'): set when
      ;; `narrow-to-region' or `widen' changes this buffer's restrictions,
      ;; and cleared by the redisplay once the window shows the new
      ;; bounds. It is a flag on the *buffer*, not a global "redraw
      ;; everything" - a `save-restriction' that changes the bounds and
      ;; puts them back before redisplay is therefore a no-op, which is
      ;; what `reconsider_clip_changes' (`xdisp.c:17293') decides.
      ;; ^ The cursor - GNU Emacs's `BUF_PT (buf)`, which is the field
      ;; `PT` on the buffer (`buffer.h:1078`). It is a `buffer-text`
      ;; *position*: one-based, the convention the class speaks, and
      ;; Emacs's own. Emacs keeps `PT' on the buffer for the same reason
      ;; it is here - it is not derivable from the gap, which can sit
      ;; anywhere - and `point' (`editfns.c') is `BUF_PT' of the current
      ;; buffer and nothing more.
      (undo       text-editor-undo-list     set!text-editor-undo-list)
      ;; ^ The buffer's undo list, GNU Emacs's `buffer-undo-list'. A
      ;; list, newest entry first, of the edits that can be undone; or
      ;; `#t`, which is Emacs's `t', meaning that the recording of undo
      ;; information is disabled. The empty list is Emacs's `nil':
      ;; recording is enabled but there is nothing to undo.
      ;;
      ;; **The sentinel is `#t', as Emacs's is `t'.** It was `#f' until
      ;; 2026-10-14: behaviourally identical, and *inverted* in
      ;; representation, which is the dangerous kind of departure -
      ;; Emacs's `t' is true and this tree's `#f' was false, so a reader
      ;; that tested the list for truth rather than for the sentinel read
      ;; it backwards. `undo.scm`'s `text-editor-undo-recording?` is the
      ;; C's own test, `undo.c`'s `!EQ (BUF_UNDO_LIST (buf), Qt)`. See
      ;; the "Undo" section below for the entry formats.
      (save-modiff text-editor-save-modiff  set!text-editor-save-modiff)
      (modtime    %buffer-modtime         set!%buffer-modtime)
      ;; ^ GNU Emacs's `b->modtime' (`buffer.h:649'), the modification
      ;; time of the file the buffer visits, as the C's `struct
      ;; timespec' - here a pair of `(SECONDS . NANOSECONDS)'.
      ;;
      ;; **The nanoseconds carry two sentinels, as the C's do**
      ;; (`buffer.h:314'): `UNKNOWN_MODTIME_NSECS' (-2) is "no time is
      ;; known", which is what a buffer that visits nothing holds, and
      ;; `NONEXISTENT_MODTIME_NSECS' (-1) is "the file is not there".
      ;; `buffer-visited-file-modtime' (`fileio.c:6157') is what reads
      ;; them, and it is why the field is not simply a Lisp time: those
      ;; two answers have no time to be.
      ;;
      ;; It is recorded when a file is visited and again when it is
      ;; written, and what it is *for* is the `(t . TIME)' undo entry:
      ;; undoing back to the mark of the last save makes the buffer
      ;; unmodified again only while the time it recorded still matches
      ;; this one. Save in between and this changes, the entry goes
      ;; stale, and the undo does not claim the buffer matches a file it
      ;; no longer matches.
      (modtime-size %buffer-modtime-size    set!%buffer-modtime-size)
      ;; ^ GNU Emacs's `b->modtime_size' (`buffer.h:661'), the visited
      ;; file's size as of that same stat, or -1 for "not from a stat".
      ;; `verify-visited-file-modtime' compares it beside the time,
      ;; because a file can be rewritten within the resolution of the
      ;; clock and keep the same timestamp.
      (cache-long-scans text-editor-cache-long-scans
                        set!text-editor-cache-long-scans)
      ;; ^ GNU Emacs's `cache-long-scans' (`buffer.c:5786'), a
      ;; `DEFVAR_PER_BUFFER' whose default is **true**: "Non-nil means
      ;; that Emacs should use caches in attempt to speedup buffer
      ;; scans... There is no reason to set this to nil except for
      ;; debugging purposes." It is the switch both region caches hang
      ;; on - `find_newline' consults it before making one
      ;; (`search.c:618'), and `width_run_cache_on_off' checks it too.
      ;; It lives on the buffer because that is where Emacs declares
      ;; it, and `find-newline' is below the library that would
      ;; otherwise hold it.
      ;; ^ GNU Emacs's `SAVE_MODIFF' (`buffer.h'), a field of
      ;; `struct buffer': the value of the text's `modiff' when the
      ;; buffer was last in sync with its file. There is no flag
      ;; beside it - `buffer-modified-p' *is* the comparison
      ;; `SAVE_MODIFF < MODIFF', which is what `buffer-modified-p'
      ;; answers and what `set-buffer-modified-p' maintains.
      ;; It is cleared by saving and by undoing back past every change
      ;; made since the last save.
      ;; **`deactivate-mark' is NOT a field of `struct buffer' and is not a
      ;; field here either.** GNU Emacs declares it in `keyboard.c:14030'
      ;; - `DEFVAR_LISP ("deactivate-mark", Vdeactivate_mark)' followed by
      ;; `Fmake_variable_buffer_local' - so it is a *Lisp variable* that is
      ;; automatically buffer-local: a global whose value the current
      ;; buffer may shadow. It was a slot of this record until 2026-10-12,
      ;; which is the same shape read from the wrong direction: a slot
      ;; cannot be `let'-bound, cannot be `setq'-ed by ported Lisp, and
      ;; has no name for a user to set.
      ;;
      ;; It is a buffer-local *variable* now, keyed by the symbol
      ;; `deactivate-mark' in the table `buffer-local-value' and
      ;; `set-buffer-local-value!' read - the same arrangement
      ;; `transient-mark-mode', `mark-ring' and `list-buffers-directory'
      ;; already use. Nothing declares it: a key needs no definition, and
      ;; the global it falls back to is `#f', which is
      ;; `Vdeactivate_mark = Qnil'. So the reads and writes are
      ;;
      ;;     (buffer-local-value (current-buffer) 'deactivate-mark #f)
      ;;     (set-buffer-local-value! (current-buffer) 'deactivate-mark #t)
      ;;
      ;; and there are eight of them: `insdel.scm`'s
      ;; `prepare-to-modify-buffer-1` sets it ("Buffer modifications store
      ;; t in this variable"), `keyboard.scm`'s command loop clears it
      ;; before each command and applies it after, `mouse.scm` clears it
      ;; when a drag sets its own region, and `simple.scm` sets it from
      ;; the commands that change the buffer.
      ;;
      ;; The alternative - a named accessor pair declared here - was
      ;; rejected because it invents two names Emacs has not got, and
      ;; because the variable's *name* is what Lisp sets. The hazard of
      ;; it is a misspelt key, which the compiler cannot catch; the eight
      ;; sites are listed above so a sweep can find them.
      (mark       %mark-marker           set!%mark-marker)
      ;; ^ The buffer's mark, GNU Emacs's `mark': a <marker-type>, which
      ;; is what makes it survive the text around it changing. It points
      ;; nowhere until the mark is set. `TEXT-EDITOR-MARK' is the
      ;; accessor Lisp would see - the position, as Emacs's `(mark)' -
      ;; so this slot is private.
      (overlays   buffer-overlays-tree set!buffer-overlays-tree)
      ;; ^ GNU Emacs's `struct buffer''s `overlays' field
      ;; (`buffer.h:718') - "the interval tree containing this buffer's
      ;; overlays". False until the first overlay is made, which is the
      ;; C's `add_buffer_overlay': "if (! b->overlays) b->overlays =
      ;; itree_create ();".
      ;;
      ;; **It is a field of the record now, and it used to be a list in
      ;; a weak table beside the record.** The list was the pre-29.1
      ;; shape Emacs used - a walk per lookup, and an insertion-sort per
      ;; `make-overlay' - and it made isearch's lazy highlight quadratic
      ;; in the number of matches on screen. `(schemacs itree)'
      ;; is the structure that replaced it, and `buffer.h' keeps it on
      ;; the buffer, so this record does too.
      (read-only  text-editor-read-only-flag set!text-editor-read-only-flag)
      ;; ^ Whether the buffer refuses to be changed, GNU Emacs's
      ;; `buffer-read-only'. The insert and delete procedures signal an
      ;; error while it is set, so nothing can change the text by
      ;; accident - including undo, which is why the undo procedure
      ;; refuses too. It is independent of the modified flag: a buffer
      ;; can be read-only and modified at once.
      (name       text-editor-buffer-name set!text-editor-buffer-name)
      ;; ^ The buffer's name, GNU Emacs's `buffer-name': what the mode
      ;; line shows, and what distinguishes one buffer from another in
      ;; the messages that name them. A buffer visiting a file is named
      ;; after the file, without its directory (Emacs's
      ;; `create-file-buffer' uses `file-name-nondirectory'), and a
      ;; buffer with no file has a name of its own - "*scratch*",
      ;; "*Completions*". The default is Emacs's for a buffer made by
      ;; `generate-new-buffer'.
      (file-name  text-editor-file-name    set!text-editor-file-name)
      ;; ^ The file the buffer visits, GNU Emacs's `buffer-file-name',
      ;; or false when it visits none. It is the path the buffer was
      ;; read from and the one `save-buffer' writes back to - which is
      ;; why it is the buffer's and not the window's: two windows can
      ;; show the same buffer, and a window can show a buffer that
      ;; visits no file at all.
      (pt-marker   %buffer-pt-marker   set!%buffer-pt-marker)
      (begv-marker %buffer-begv-marker set!%buffer-begv-marker)
      (zv-marker   %buffer-zv-marker   set!%buffer-zv-marker)
      (base-buffer %buffer-base-buffer set!%buffer-base-buffer)
      ;; ^ GNU Emacs's `b->base_buffer' (`buffer.h:506'): the base
      ;; buffer an indirect buffer is indirect to, or false for a buffer
      ;; that owns its text. It is the *base's* base for a request to
      ;; make an indirect of an indirect - Emacs allows no double
      ;; indirection (`buffer.c:857'). `buffer-base-buffer' is the
      ;; accessor Lisp sees.
      ;; ^ GNU Emacs's `b->pt_marker', `b->begv_marker' and
      ;; `b->zv_marker' (`buffer.h:492` and beside it): the markers that
      ;; record PT, BEGV and ZV while the buffer is *not* current. They
      ;; are made only when the buffer gains an indirect buffer
      ;; (`make-indirect-buffer', `buffer.c:910`), because until then
      ;; nothing else can move its point, and they are in the shared
      ;; text's marker chain - so an edit through any buffer on that
      ;; text moves them and the base buffer's point follows. False
      ;; means "no markers"; `BUF_PT' and friends read the field then.
      )

    (define (allocate-buffer)
      ;; A new buffer: one `buffer-text`, no text, an empty undo list, and
      ;; the buffer-level state GNU Emacs's `struct buffer` carries -
      ;; `buffer.c`'s `make_buffer` and `Fget_buffer_create`.
      ;;
      ;; **It takes no arguments on purpose.** It used to take a
      ;; line-break protocol and a properties list, both of them the
      ;; previous author's: the protocol existed to drive a line editor
      ;; that no longer exists (the engine keeps one sequence of
      ;; characters, so a line break is a character like any other), and
      ;; the properties list was an association list of text properties
      ;; where this tree now keeps `BUFFER_INTERVALS` - the interval
      ;; tree, in `(schemacs intervals)`. Neither had a caller.
      ;;--------------------------------------------------------------
      (let ()
        (make<buffer>
         ;; Emacs's `BEG' is 1, and every position the class answers is in
         ;; that coordinate system. The gap is `GAP_BYTES_MIN' because
         ;; that is what a fresh buffer's is: `buffer.c:607' sets
         ;; `BUF_GAP_SIZE (b) = 20' and allocates exactly that (plus the
         ;; NUL anchor) before anything is inserted. It used to be 4096,
         ;; which was the previous author's *line* count for a store that
         ;; held lines rather than characters.
         (new-buffer-text 1 *gap-bytes-min*)
         ;; the newline cache, made on first use
         #f
         1
         ;; BEGV and ZV: a fresh buffer is not narrowed, so they are the
         ;; text's own BEG and Z (`BEG' is 1 and a fresh Z is 1).
         1 1
         ;; `clip_changed' starts false (`reset_buffer', `buffer.c:1099').
         #f
         ;; A newly created buffer records undo information from the
         ;; start, as in GNU Emacs.
         '()
         ;; `SAVE_MODIFF' starts at 1 and so does the text's `modiff',
         ;; which is what makes a fresh buffer unmodified: `1 < 1' is
         ;; false. Emacs sets the one to 1 at `buffer.c:631' and a fresh
         ;; buffer reports a tick of 1. Beside it a fresh buffer's
         ;; visited-file time is unknown and its size unrecorded, which
         ;; is `reset_buffer''s pair (`buffer.c:1094') exactly -
         ;; `(make_timespec (0, UNKNOWN_MODTIME_NSECS))' and -1. Long
         ;; scans are cached and the buffer is writable.
         1 (cons 0 -2) -1 #t #f
         ;; The mark, pointing nowhere until it is set, an empty
         ;; marker chain, and no overlays - `b->overlays' is NULL until
         ;; the first `make-overlay', as `allocate_buffer' leaves it.
         ((*make-marker-function*))
         #f
         ;; Named as `generate-new-buffer' names a buffer it makes, and
         ;; visiting no file.
         "Untitled" #f
         ;; no PT/BEGV/ZV markers until an indirect buffer needs them,
         ;; and no base buffer while it owns its own text
         #f #f #f #f
         )))

    ;;------------------------------------------------------------
    ;; The text's own fields, reached through the buffer
    ;;
    ;; GNU Emacs keeps the marker chain and the interval tree on
    ;; `struct buffer_text', not on `struct buffer'
    ;; (`buffer.h:142-143`: `BUF_MARKERS (buf) == buf->text->markers',
    ;; `BUF_INTERVALS (buf) == buf->text->intervals'), precisely so that
    ;; a base buffer and its indirect buffers share them: one edit
    ;; adjusts every sharing buffer's markers, and one property tree is
    ;; authoritative. The storage moved there; these four procedures
    ;; keep the names the rest of the tree uses, so the change is
    ;; invisible above this library.
    ;;--------------------------------------------------------------
    (define (buffer-markers buffer)
      (buffer-text-markers (text-editor-text buffer)))
    (define (set!buffer-markers buffer value)
      (set!buffer-text-markers (text-editor-text buffer) value))
    ;; These four are ordinary procedures now rather than the record
    ;; accessors `define-record-type' generates, and Guile 3.0.11's
    ;; -O2 compiler crashes renumbering `intervals.scm' (`not found
    ;; 11436') when it compiles against them inlined. Marking the
    ;; bindings assigned keeps the compiler from treating them as
    ;; pure/inlinable candidates - the same self-assignment the tree
    ;; uses for a defvar a user `setq's. -O0 and -O1 are unaffected
    ;; either way.
    (set! buffer-markers buffer-markers)
    (set! set!buffer-markers set!buffer-markers)

    ;;------------------------------------------------------------
    ;; BUF_PT, BUF_BEGV and BUF_ZV (`buffer.h:930-966')
    ;;
    ;; "buf == current_buffer ? PT : pt_marker is nil ? buf->pt :
    ;; marker_position (pt_marker)" - the point of the current buffer
    ;; is its field, and the point of any other buffer that has markers
    ;; is read from them, because an edit elsewhere in the shared text
    ;; moved the marker. The fields are written only for the current
    ;; buffer (`SET_BUF_PT_BOTH'), which is why a switch must record
    ;; before it changes and fetch after.
    ;;--------------------------------------------------------------
    (define (buffer-pt buffer)
      (if (eq? buffer (current-buffer))
          (%buffer-pt buffer)
          (let ((m (%buffer-pt-marker buffer)))
            (if m ((*marker-position-function*) m) (%buffer-pt buffer)))))
    (define (set!buffer-pt buffer value)
      (set!%buffer-pt buffer value))
    (define (buffer-begv buffer)
      (if (eq? buffer (current-buffer))
          (%buffer-begv buffer)
          (let ((m (%buffer-begv-marker buffer)))
            (if m ((*marker-position-function*) m) (%buffer-begv buffer)))))
    (define (set!buffer-begv buffer value)
      (set!%buffer-begv buffer value))
    (define (buffer-zv buffer)
      (if (eq? buffer (current-buffer))
          (%buffer-zv buffer)
          (let ((m (%buffer-zv-marker buffer)))
            (if m ((*marker-position-function*) m) (%buffer-zv buffer)))))
    (define (set!buffer-zv buffer value)
      (set!%buffer-zv buffer value))

    (define (record-buffer-markers buffer)
      ;; GNU Emacs's `record_buffer_markers' (`buffer.c:766'): write the
      ;; buffer's PT, BEGV and ZV into its markers, so that edits made
      ;; while it is not current move them.
      ;;--------------------------------------------------------------
      (let ((pt (%buffer-pt-marker buffer)))
        (when pt
          ((*set-marker-function*) pt (%buffer-pt buffer) buffer)
          ((*set-marker-function*) (%buffer-begv-marker buffer)
                                  (%buffer-begv buffer) buffer)
          ((*set-marker-function*) (%buffer-zv-marker buffer)
                                  (%buffer-zv buffer) buffer))))

    (define (fetch-buffer-markers buffer)
      ;; GNU Emacs's `fetch_buffer_markers' (`buffer.c:784'): read the
      ;; markers back into the fields when the buffer becomes current
      ;; again.
      ;;--------------------------------------------------------------
      (let ((pt (%buffer-pt-marker buffer)))
        (when pt
          (set!%buffer-pt buffer ((*marker-position-function*) pt))
          (set!%buffer-begv buffer
                            ((*marker-position-function*)
                             (%buffer-begv-marker buffer)))
          (set!%buffer-zv buffer
                          ((*marker-position-function*)
                           (%buffer-zv-marker buffer))))))

    (define (%record-buffer-state buffer)
      ;; Leaving BUFFER as the current buffer: `record_buffer_markers'
      ;; plus the undo list, which an indirect buffer shares by being
      ;; copied at the switch (`buffer.c:2371').
      ;;--------------------------------------------------------------
      (record-buffer-markers buffer)
      (let ((base (%buffer-base-buffer buffer)))
        (if base
            (begin
              ;; "Put the undo list back in the base buffer, so that it
              ;; appears that an indirect buffer shares the undo list of
              ;; its base."
              (set!text-editor-undo-list base (text-editor-undo-list buffer)))
            #f)))

    (define (%fetch-buffer-state buffer)
      ;; Entering BUFFER as the current buffer: "Get the undo list from
      ;; the base buffer" (`buffer.c:2381'), and the markers' positions.
      ;;--------------------------------------------------------------
      (let ((base (%buffer-base-buffer buffer)))
        (when base
          (set!text-editor-undo-list buffer (text-editor-undo-list base))))
      (fetch-buffer-markers buffer))

    (define show-text-editor
      ;; Write a buffer to a port the way GNU Emacs writes one, which is
      ;; `print_object`'s `PVEC_BUFFER` case (`print.c:1895`):
      ;;
      ;;     if (!BUFFER_LIVE_P (XBUFFER (obj)))
      ;;       print_c_string ("#<killed buffer>", printcharfun);
      ;;     else if (escapeflag)
      ;;       { print_c_string ("#<buffer ", ...
      ;;         print_string (BVAR (XBUFFER (obj), name), ...
      ;;     else
      ;;       print_string (BVAR (XBUFFER (obj), name), ...
      ;;
      ;; so `prin1` is `#<buffer NAME>`, `princ` is the bare name, and a
      ;; buffer that is not live is `#<killed buffer>` - and `BUFFER_LIVE_P`
      ;; is `!NILP (BVAR (b, name))` (`buffer.h:1143`), which makes
      ;; liveness the name being there, which is the nearest thing this
      ;; tree has to it. This is the `escapeflag` answer, because a Guile
      ;; record printer is handed the record and a port and nothing that
      ;; says which of the two it is - and `write`, which is what a REPL
      ;; echoes with, is `prin1`.
      ;;
      ;; **It used to write the whole buffer out**, line by line and
      ;; quoted, and that is what the first person to type
      ;; `(find-file "README.md")` at the back door saw: a screenful of
      ;; the file where the answer was one word. Emacs's `find-file`
      ;; answers the *buffer*, and a buffer prints as its name and nothing
      ;; else. It was also the expensive way round - a printed buffer
      ;; looked like a list of strings because `text-editor-line-string`
      ;; builds a fresh string for every line, so echoing a buffer
      ;; allocated one string per line of it. The storage was never a list
      ;; of strings: it is one `buffer-text`, a `u32vector` with a gap.
      ;;
      ;; **Cheap on purpose**, as well: a record printer is what runs when
      ;; Guile prints a *backtrace*, and one that walks the buffer there
      ;; has crashed before now.
      ;;--------------------------------------------------------------
      (case-lambda
       ((ed) (show-text-editor ed (current-output-port)))
       ((ed port)
        (let ((name (text-editor-buffer-name ed)))
          (if name
              (begin (display "#<buffer " port)
                     (display name port)
                     (display ">" port))
              (display "#<killed buffer>" port))))))


    (cond-expand
     (guile
      (set-record-type-printer! <buffer> show-text-editor)
      )
     (else)
     )



    (define *inhibit-read-only* (make-parameter #f))
    ;; ^ GNU Emacs's `inhibit-read-only' (`buffer.c':5885): "Non-nil means
    ;; disregard read-only status of buffers or characters. A non-nil
    ;; value that is a list means disregard `buffer-read-only' status, and
    ;; disregard a `read-only' text property if the property value is a
    ;; member of the list. Any other non-nil value means disregard
    ;; `buffer-read-only' and all `read-only' text properties."
    ;;
    ;; Emacs defines it in buffer.c and *reads* it from insdel.c, which is
    ;; this library - and here the read is the other way round, because
    ;; the engine cannot import the library that imports it. So it is held
    ;; here and `buffer.sld' re-exports it, the same arrangement as
    ;; `*text-property-offset-function*' below. A command writes into a
    ;; read-only buffer with
    ;; `(parameterize ((*inhibit-read-only* #t)) ...)'.
    ;;
    ;; Not ported: the *list* value's meaning for `read-only' text
    ;; properties. The engine's insert and delete do not know about text
    ;; properties at all - see `barf-if-buffer-read-only' - so any non-nil
    ;; value is the "disregard all of it" case.

    (define (buffer-beg ed)
      ;; GNU Emacs's `point-min' (`editfns.c'): "the minimum permissible
      ;; value of point in the current buffer. This is 1, unless
      ;; narrowing ... is in effect." It is `BEGV'.
      ;;
      ;; **Every scan that asks this library where the text starts is
      ;; asking `BEGV`** - the C's scanners all bound themselves by
      ;; `BEGV`/`ZV`, which is why the name answers the accessible portion
      ;; and not the `buffer_text`'s own base. The whole text is
      ;; `buffer-text-base`/`buffer-text-z` of `(text-editor-text ed)`,
      ;; which is what `widen`, `erase-buffer` and `buffer-size` read.
      ;;--------------------------------------------------------------
      (buffer-begv ed))

    (define (buffer-z ed)
      ;; GNU Emacs's `point-max' (`editfns.c'): one past the last
      ;; character of the *accessible* portion - `ZV'.
      ;;--------------------------------------------------------------
      (buffer-zv ed))

    (define (fetch-char ed pos)
      ;; GNU Emacs's `FETCH_CHAR (pos)' (`buffer.h'): the character at
      ;; POS in ED, or #f when POS is outside it. It answers a
      ;; *character* and not a code point, where `buffer-text-ref' - the
      ;; store's own read - answers the integer elisp and `FETCH_CHAR'
      ;; deal in.
      ;;
      ;; **`FETCH_CHAR' is a macro over `BUF_BEG_ADDR', and this library
      ;; is that macro's home here** - it owns the record, `BEG' and `Z'
      ;; (`buffer.h:992') and the text, which is the same set of things
      ;; the macro reaches through. It has no Lisp name in Emacs, so the
      ;; tree's own spelling stands; it was `engine.scm`'s until
      ;; 2026-10-13, where it sat with the writers it has nothing to do
      ;; with.
      ;;
      ;; `char-after' (`editfns.c:1038') is the Lisp door onto this, for
      ;; the current buffer and with point as the default; this is the
      ;; read below it, and every caller of it names the buffer.
      ;;
      ;; **A byte character reads as U+FFFD**, through the same
      ;; `code-point->char` rule everything above the store uses: a byte
      ;; character has no Scheme character to be (it is above
      ;; `#x10FFFF'), and `integer->char` raised on it - "Value out of
      ;; range -1 to <1114111>: 4194178". Found by opening a file whose
      ;; bytes decode to byte characters: `set-auto-mode`'s
      ;; `skip-chars-forward` walked the first line and died there.
      ;;--------------------------------------------------------------
      (and (<= (buffer-beg ed) pos)
           (< pos (buffer-z ed))
           (code-point->char (buffer-text-ref (text-editor-text ed) pos))))

    (define (set-point ed position)
      ;; GNU Emacs's `SET_PT' (`buffer.h:170'), as `Fgoto_char'
      ;; (`editfns.c:233') uses it: put ED's point at POSITION, clipped
      ;; into the buffer. Answers nothing.
      ;;
      ;; **`SET_PT' is a macro over the point slot, and this library is
      ;; its home here** - it owns the record and the `BEG'/'Z' the clip
      ;; runs against, the same reason `fetch-char' is above. It was
      ;; `engine.scm`'s under the invented name `text-editor-set-cursor'
      ;; until 2026-10-13, where it stood among the writers it has
      ;; nothing to do with.
      ;;
      ;; The C's `set_point' (`intervals.c:1776') does **not** clip: it
      ;; asserts the position is in range, and `Fgoto_char' is what
      ;; clips first - `SET_PT (clip_to_bounds (BEGV, XFIXNUM
      ;; (position), ZV))'. Measured on Emacs 31.1, `(goto-char 999)' on
      ;; a 7-character buffer leaves point at 7 and `(goto-char 0)' at
      ;; 1, silently. This is that clipping SET_PT, so a caller may hand
      ;; it a position it has not bounds-checked.
      ;;
      ;; `goto-char' (`editfns.scm') is the Lisp door onto this - the
      ;; current buffer, a marker or a number, answering the POSITION it
      ;; was given; this is the write below it, and every caller names
      ;; its buffer.
      ;;
      ;; The integer test is the Scheme stand-in for the C's `ptrdiff_t'
      ;; parameter, which cannot be handed anything else; a non-number is
      ;; `wrong-type-argument` in Emacs's `goto-char`.
      ;;--------------------------------------------------------------
      (if (integer? position)
          (set!buffer-pt ed
             (max (buffer-beg ed)
                  (min (buffer-z ed) position)))
          (error "text editor index must be set with an integer" position)))

    (define (buffer-overlay-modified-tick buffer)
      ;; `BUF_OVERLAY_MODIFF` (`buffer.h`): the tick an overlay or a text
      ;; property raises, which `MODIFF` does not always follow - which is
      ;; why the two exist apart, and why `window_outdated` asks both.
      ;;--------------------------------------------------------------
      (buffer-text-overlay-modiff (text-editor-text buffer)))

    (define buffer-modified-tick
      ;; GNU Emacs's `buffer-modified-tick' (`buffer.c:1631'): "Return
      ;; BUFFER's modification tick." It answers `MODIFF', which every
      ;; change to the text raises, so two readings that differ mean the
      ;; buffer changed in between - which is the question the line-break
      ;; cache and redisplay freshness both ask. The DEFUN is `0, 1, 0',
      ;; so BUFFER is optional.
      ;;
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed one-argument clause.
      ;;--------------------------------------------------------------
      (case-lambda
       ((buffer)
        (buffer-text-modiff (text-editor-text (or buffer (current-buffer)))))
       (rest
        (buffer-text-modiff (text-editor-text (or (and (pair? rest) (car rest))
                                                  (current-buffer)))))))

    (define buffer-chars-modified-tick
      ;; The same, for changes to the *characters* alone: GNU Emacs's
      ;; `buffer-chars-modified-tick' (`buffer.c:1631'). A change to a
      ;; text property raises `modiff' and not this one, so a cache of
      ;; something computed from the characters is not invalidated by a
      ;; fontification change. BUFFER is optional, as above.
      ;;
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed one-argument clause.
      ;;--------------------------------------------------------------
      (case-lambda
       ((buffer)
        (buffer-text-chars-modiff (text-editor-text (or buffer (current-buffer)))))
       (rest
        (buffer-text-chars-modiff (text-editor-text (or (and (pair? rest) (car rest))
                                                        (current-buffer)))))))

    (define buffer-modified-p
      ;; GNU Emacs's `buffer-modified-p' (buffer.c:1506): "Return non-nil
      ;; if BUFFER was modified since its file was last read or saved. No
      ;; argument or nil as argument means use current buffer as BUFFER."
      ;;
      ;; Not a flag: it is the comparison
      ;;
      ;;     BUF_SAVE_MODIFF (buf) < BUF_MODIFF (buf)
      ;;
      ;; and the DEFUN is `0, 1, 0', so BUFFER is optional.
      ;;
      ;; **Host optimization (not in Emacs; DEPARTURES.md, 2026-12-23
      ;; seventh pass).** Fixed one-argument clause.
      ;;--------------------------------------------------------------
      (case-lambda
       ((buffer)
        (let ((ed (or buffer (current-buffer))))
          (< (text-editor-save-modiff ed) (buffer-modified-tick ed))))
       (rest
        (let ((ed (or (and (pair? rest) (car rest)) (current-buffer))))
          (< (text-editor-save-modiff ed) (buffer-modified-tick ed))))))

    (define (%text-editor-incr-modiff! ed len)
      ;; Raise the modification counter by `modiff_incr''s rule
      ;; (`lisp.h:4142'): one for a change that is not to the characters,
      ;; and `elogb (len) + 1' - the base-2 logarithm of the size, plus
      ;; one - for one that is. Raising it more for a bigger change but
      ;; only logarithmically is what stops a large edit racing the
      ;; counter away; and `chars_modiff' follows `modiff' only for a
      ;; change to the characters (`insdel.c:929').
      ;;--------------------------------------------------------------
      (let ((text (text-editor-text ed)))
        (set!buffer-text-modiff
         text (+ (buffer-text-modiff text)
                 (if (or (not len) (= len 0))
                     1
                     (+ 1 (let loop ((n len) (w 0))
                            (if (<= n 1) w (loop (quotient n 2) (+ w 1))))))))
        (when (and len (> len 0))
          (set!buffer-text-chars-modiff text (buffer-text-modiff text)))))

    (define (buffer-read-only? ed)
      ;; Whether ED refuses to be changed. GNU Emacs's
      ;; `buffer-read-only'.
      ;;--------------------------------------------------------------
      (text-editor-read-only-flag ed))

    (define (set!buffer-read-only ed flag)
      ;; Set whether ED refuses to be changed: the variable GNU Emacs
      ;; keeps as `buffer-read-only', and that its `read-only-mode'
      ;; toggles.
      ;;--------------------------------------------------------------
      (set!text-editor-read-only-flag ed (and flag #t)))

    (define (barf-if-buffer-read-only . rest)
      ;; GNU Emacs's `barf-if-buffer-read-only' (`buffer.c:2453'):
      ;; "Signal a `buffer-read-only' error if the current buffer is
      ;; read-only. If the text under POSITION (which defaults to point)
      ;; has the `inhibit-read-only' text property set, the error will
      ;; not be raised."
      ;;
      ;; **This is `buffer.c`'s and it is here, not in `editfns.scm`
      ;; where it used to be.** `insdel.c`'s `prepare_to_modify_buffer_1`
      ;; is its main caller and `insdel.scm` sits above this library and
      ;; below `editfns.scm`, so a copy in editfns was unreachable from
      ;; the one place that needs it most - and the two would have been
      ;; free to disagree.
      ;;
      ;; The C's test is three parts, in this order: the buffer is
      ;; read-only, `inhibit-read-only' is nil - the global a command
      ;; let-binds to write into a read-only buffer - and the *text
      ;; property* is nil where the change is. The property is read
      ;; through a seam because the interval tree's lookups are
      ;; `intervals.scm`'s and that library is above this one; the seam
      ;; is cold, since the C's `&&` asks it only when the first two
      ;; tests have already passed.
      ;;
      ;; Not ported: the `read-only` text property, which makes a piece
      ;; of an otherwise writable buffer read-only. Nothing consults it.
      ;;--------------------------------------------------------------
      (when (and (buffer-read-only? (current-buffer))
                 (not (*inhibit-read-only*))
                 (let ((lookup (*get-text-property-function*)))
                   (or (not lookup)
                       (not (lookup (if (pair? rest) (car rest)
                                        (buffer-pt (current-buffer)))
                                    'inhibit-read-only)))))
        (error "Buffer is read-only")))

    (define (validate-region b e)
      ;; GNU Emacs's `validate_region` (`buffer.c:2492`): put the two ends
      ;; of a region in order, check them against the buffer's bounds, and
      ;; answer the pair the caller should use. It is the first line of
      ;; every region-taking DEFUN - `casify_region` is one - and it
      ;; exists because the two ends arrive in whatever order the caller
      ;; had them, so each one has to be sorted before it can be used.
      ;;
      ;; **Not carried**: the C's `fix_position` coerces a marker to its
      ;; position before anything is compared, and it is `buffer.c`'s. The
      ;; callers here were the region commands, whose `region-beginning`
      ;; and `region-end` answer integers, so there was no marker to
      ;; coerce. `comint-send-input` is the first caller that passes one
      ;; (`buffer-substring` of the process marker, `comint.el:1974`),
      ;; and the C's `validate_region` does coerce - through the seam
      ;; `marker.scm` installs, because that library is above this one.
      ;;--------------------------------------------------------------
      (let* ((fix (or (*check-fixnum-coerce-marker-function*)
                      (lambda (x _b) x)))
             (b (fix b (current-buffer)))
             (e (fix e (current-buffer)))
             (beg (if (< e b) e b))
             (end (if (< e b) b e))
             (ed (current-buffer)))
        (if (not (and (<= (buffer-beg ed) beg) (<= end (buffer-z ed))))
            (error "Args out of range" ed b e))
        (values beg end)))

    ;;----------------------------------------------------------------
    ;; The generalized-variable places of this file - `gv.el:370`.
    ;;----------------------------------------------------------------

    (gv-define-simple-setter overlay-get overlay-put)
    ;; `gv.el:376`: `(setf (overlay-start OV) POS)` moves the overlay.
    (gv-define-simple-setter overlay-start
      (lambda (ov pos) (move-overlay ov pos (overlay-end ov)) pos))
    (gv-define-simple-setter overlay-end
      (lambda (ov pos) (move-overlay ov (overlay-start ov) pos) pos))



    ))
