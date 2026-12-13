(import
  (scheme base)
  (only (scheme lazy) force)
  (schemacs keymap)
  ;; `kbd' is the tree's spelling of a *key* - `(kbd "C-x")' is the event
  ;; vector `#(24)' - and it is `character.sld''s, where the C's
  ;; `make_lispy_event' arithmetic lives. `event-convert-list' is
  ;; `keyboard.c''s consumer of a Lucid event type list.
  (only (schemacs character) kbd event-convert-list)
  ;; The modal lookup state is `read_key_sequence''s, so it lives in
  ;; `keyboard.sld' beside the loop that calls it; what is tested here is
  ;; that it walks a map and a *list* of maps the way Emacs does.
  (only (schemacs keyboard)
        new-modal-lookup-state modal-lookup-state-type?
        modal-lookup-state-step! modal-lookup-state-key-index
        modal-lookup-state-keymaps
        ;; `keymap.el`'s name lookup (a placement departure in
        ;; keyboard.scm: its arms call `key-binding` and
        ;; `command-remapping`, which live there).
        keymap-lookup)
  ;; `vconcat` is `fns.c:750`'s, and `append-key` is built on it.
  (only (schemacs fns) vconcat)
  ;; `defvar-keymap`'s `:doc` records Emacs's `variable-documentation`
  ;; symbol property, so the test reads it back with `get`.
  (only (schemacs symbol-props) get)
  (only (srfi 64) test-begin test-end
        test-assert test-equal test-eq)
  )

(test-begin "schemacs_keymap")

;; -------------------------------------------------------------------------------------------------
;;
;; **A key is a string or a vector of *events*, and nothing else.** In GNU
;; Emacs an event is an integer carrying its own modifier bits - `C-x' is
;; 24 and `(kbd "C-x")' is `#(24)' - or a symbol naming a key that is not
;; a character (`left', `f10', `M-up').
;;
;; A modifier *name* is allowed in exactly one place: the Lucid event type
;; list `(control ?x)', which goes through `event-convert-list'
;; (`keyboard.c:7832') as `Fdefine_key' does (`keymap.c:1156'). A bare
;; list of *modifier symbols* is not a key in Emacs at all, and is what
;; this tree was purged of - `'ctrl' appeared in no Emacs file.
;;
;; `keymap-index' normalises any spelling to the list of events the key
;; is made of, and `keymap-index->events' reads a key back. The two are
;; the same function, because a key IS its events here.

(define (kbd->events s) (keymap-index (kbd s)))

(define C-M-x (kbd->events "C-M-x"))
(define C-c_C-c (kbd->events "C-c C-c"))
(define C-g (kbd->events "C-g"))
(define left-arrow-key (kbd->events "<left>"))
(define C-left-arrow-key (kbd->events "C-<left>"))

(test-equal "the events of a chord" '(24 3) (kbd->events "C-x C-c"))
(test-equal "a named key is a symbol event" '(left) left-arrow-key)
(test-equal "a modifier on a named key is part of its name"
  '(C-left) C-left-arrow-key)

(test-equal "the same key spelled with kbd and as a raw event vector"
  (kbd->events "C-x") (keymap-index #(24)))

(test-equal "a key description string and its events agree"
  (kbd->events "C-x C-c") (keymap-index "C-x C-c"))

(test-equal "a bare character is the event its code point names"
  '(97) (keymap-index #\a))
(test-equal "...and so is a character above the control range"
  '(90) (keymap-index #\Z))

;; `keymap-index' is idempotent, which is what lets every reader in the
;; library call it without asking which spelling it was handed.
(test-equal "a key that is already events comes back as itself"
  '(24 3) (keymap-index (keymap-index (kbd "C-x C-c"))))

(test-equal "no key at all" #f (keymap-index '()))
(test-equal "...and a false key" #f (keymap-index #f))

;; A *Lucid event type list* is one event, and it is an element of a key
;; sequence rather than the sequence itself. `(control #\x)' is C-x, whose
;; event is 24 - the code the control column folds to, not a bit.
(test-equal "a Lucid event type list is one event, and it is C-x"
  (list 24)
  (keymap-index (list (list 'control #\x))))
(test-equal "...and it is what event-convert-list answers"
  (list (event-convert-list '(control #\x)))
  (keymap-index (list (list 'control #\x))))

;; Anything else is an error, and not the unspecified value. #t is not a
;; key.
(test-assert "a value that is not a key is an error"
  (guard (e (#t #t))
    (keymap-index #t)
    #f))

;; -------------------------------------------------------------------------------------------------

(define (el:keyboard-quit) "el:keyboard-quit")
(define (el:self-insert-command) "el:self-insert-command")
(define (el:eval-defun) "el:eval-defun")
(define (el:compile) "el:compile")
(define (el:comint-interrupt-subjob) "el:comint-interrupt-subjob")
(define el:left-char "el:left-char")
(define el:left-word "el:left-word")
(define el:local-command "el:local-command")
(define el:global-command "el:global-command")
(define el:find-file "el:find-file")

;; -------------------------------------------------------------------------------------------------
;; A keymap is Emacs's: bindings, a *parent*, and the char-table slot.
;;
;; There is no list of "layers" any more. The original author's library kept
;; one, with an `alt-action' field and merge policies; Emacs has no such
;; thing, the two jobs it did are `parent' and the char-table range below,
;; and the third it pretended to do - keep a shorter binding when a longer
;; one is defined under it - is a case `Fdefine_key' *refuses*. See the
;; note on `<keymap-type>' in `editor/keymap.sld'.

(test-assert "a new keymap is empty, and has no parent"
  (let ((m (keymap '*empty*)))
    (and (keymap-type? m)
         (not (keymap-parent m))
         (not (%keymap-lookup m (kbd "C-x"))))))

;; `make-sparse-keymap' takes a prompt - a string or a symbol - or one
;; keymap; anything else is refused rather than quietly making a map.
(test-assert "an argument that is neither a prompt nor a keymap is refused"
  (guard (e (#t #t)) (keymap 42) #f))
(test-assert "so is a second argument"
  (guard (e (#t #t)) (keymap '*two* (keymap '*one*)) #f))

;; ------------------------------------------------------------------
;; `store_in_keymap' and `access_keymap' - `keymap.c:730' and `:491', the
;; two functions in Emacs that touch a keymap, both keyed by ONE *event*.

(define store-km (keymap '*store*))
(store-in-keymap store-km 24 el:eval-defun)
(test-eq el:eval-defun (access-keymap store-km 24))
(test-assert (not (access-keymap store-km 25)))
(test-assert "a non-event is refused"
  (guard (e (#t #t))
    (access-keymap store-km "C-x")
    #f))
(test-assert "`keymap' is reserved for an embedded parent map"
  (guard (e (#t #t))
    (store-in-keymap store-km 'keymap el:eval-defun)
    #f))

;; ------------------------------------------------------------------
;; `define-key' and the walk a key sequence needs

(define km (keymap '*test-keymap*))
(define-key km C-c_C-c el:comint-interrupt-subjob)
(define-key km C-M-x el:eval-defun)
(define-key km C-g el:keyboard-quit)

(test-eq el:comint-interrupt-subjob (%keymap-lookup km C-c_C-c))
(test-eq el:eval-defun (%keymap-lookup km C-M-x))
(test-eq el:keyboard-quit (%keymap-lookup km C-g))
(test-assert "an unbound sequence answers #f" (not (%keymap-lookup km C-left-arrow-key)))

;; A prefix is a *keymap* in the binding, which is Emacs's submap, and
;; `access_keymap_1' recurses into it. `(kbd "C-c")' is a prefix of
;; `C-c C-c' above and is therefore a keymap rather than a command.
(test-assert "a prefix binding is a keymap"
  (keymap-type? (%keymap-lookup km (kbd "C-c"))))
(test-eq "and it reaches what is under it"
  el:comint-interrupt-subjob
  (%keymap-lookup km (kbd "C-c C-c")))

;; ------------------------------------------------------------------
;; Every event but the last must already be a prefix
;;
;; `Fdefine_key''s loop (`keymap.c:1196') looks up each event but the last,
;; makes a fresh prefix where there was nothing (`define_as_prefix'), and
;; refuses anything that is not a keymap **by name** -
;;
;;   error ("Key sequence %s starts with non-prefix key %s%s", ...)
;;
;; Without that test the walk went ahead and the store *replaced* the
;; command with a prefix, so a binding was silently destroyed. Every string
;; below is Emacs 31.1's own, measured in `emacs -Q --batch'.

(define (define-key-error keymap keys command)
  ;; The message `define-key' signals, or #f when it signals nothing.
  ;; `guard' and not `with-exception-handler': a handler that *returns*
  ;; re-raises the non-continuable exception, so it looks like it did
  ;; nothing.
  (guard (e ((error-object? e) (error-object-message e))
            (else #f))
    (define-key keymap keys command)
    #f))

(define nonprefix-km (keymap '*nonprefix*))
(define-key nonprefix-km (kbd "C-x") 'some-command)

(test-equal "Key sequence C-x f starts with non-prefix key C-x"
  (define-key-error nonprefix-km (kbd "C-x f") 'other-command))

;; ... and the binding that was there is *still* there: the refused
;; definition changed nothing.
(test-eq 'some-command (%keymap-lookup nonprefix-km (kbd "C-x")))

;; A sequence whose events really are prefixes is not an error, and the
;; binding lands.
(define prefix-km (keymap '*prefix*))
(test-assert (not (define-key-error prefix-km (kbd "C-x C-f") el:find-file)))
(test-eq el:find-file (%keymap-lookup prefix-km (kbd "C-x C-f")))

;; The name in the message is the whole prefix, not just the offending
;; event: here `C-x' is a prefix and `C-x C-f' is not.
(test-equal "Key sequence C-x C-f g starts with non-prefix key C-x C-f"
  (define-key-error prefix-km (kbd "C-x C-f g") 'g))

;; **A parent's binding does not count** - the C looks up with `noinherit'
;; set - so a child is free to define a sequence the parent has bound to a
;; command, and makes its own prefix for it.
(define child-km  (keymap '*child*))
(define parent-km (keymap '*parent*))
(define-key parent-km (kbd "C-x") 'parent-command)
(set-keymap-parent child-km parent-km)
(test-assert (not (define-key-error child-km (kbd "C-x f") 'child-command)))
(test-eq 'child-command (%keymap-lookup child-km (kbd "C-x f")))
;; The parent's own binding is untouched.
(test-eq 'parent-command (%keymap-lookup parent-km (kbd "C-x")))

;; ------------------------------------------------------------------
;; The parent chain: a child's binding shadows its parent's, and a key the
;; child leaves unbound is found in the parent. This is the whole of what
;; `define-derived-mode''s `(set-keymap-parent CHILD-map ...)' means.

(define shadow-parent (keymap '*shadow-parent*))
(define-key shadow-parent (kbd "C-a") 'parent-a)
(define-key shadow-parent (kbd "C-b") 'parent-b)
(define shadow-child (keymap '*shadow-child*))
(set-keymap-parent shadow-child shadow-parent)
(define-key shadow-child (kbd "C-a") 'child-a)

(test-eq "an unbound key is found in the parent"
  'parent-b (%keymap-lookup shadow-child (kbd "C-b")))
(test-eq "a bound key shadows the parent's"
  'child-a (%keymap-lookup shadow-child (kbd "C-a")))
(test-eq "...and the parent's own answer is unchanged"
  'parent-a (%keymap-lookup shadow-parent (kbd "C-a")))

(test-assert "a parent that is not a keymap is refused"
  (guard (e (#t #t)) (set-keymap-parent shadow-child 'not-a-keymap) #f))

;; `keymap_memberp' (`keymap.c:263'): a keymap may not become its own
;; ancestor, or a lookup would never end.
(test-assert "cyclic inheritance is refused"
  (guard (e (#t #t))
    (set-keymap-parent shadow-parent shadow-child)
    #f))
(test-assert "and a keymap may not be its own parent"
  (guard (e (#t #t))
    (set-keymap-parent shadow-parent shadow-parent)
    #f))

;; ------------------------------------------------------------------
;; The char-table slot - Emacs's `nth 1', which is where the two *range*
;; bindings live that make an unbound printing character self-insert
;;
;; A char table is the one thing this tree has not ported, so the slot
;; holds a *procedure* whose test is the range. Every expectation below is
;; Emacs 31.1's own answer, measured.

(define sil-command 'self-insert)
(define sil-map (keymap '*sil*))
(set-keymap-char-table! sil-map (self-insert-char-table sil-command))

(define (self-inserting? kbd-string)
  (eq? sil-command (%keymap-lookup sil-map (kbd kbd-string))))

;; (`(kbd " ")` is the empty key in Emacs too - a lone space is a
;; separator in a `kbd' string, and `SPC' is how the space key is spelled.)
(test-assert (self-inserting? "SPC"))
(test-assert (self-inserting? "!"))
(test-assert (self-inserting? "@"))
(test-assert (self-inserting? "M"))
(test-assert (self-inserting? "_"))
(test-assert (self-inserting? "~"))
;; ... and so does every character from 128 up - `(cons 128 (max-char))'.
(test-assert (eq? sil-command
                 (%keymap-lookup sil-map (keymap-index (list 200)))))
(test-assert (eq? sil-command
                 (%keymap-lookup sil-map (keymap-index (list 12354)))))
;; --------------------------------------------------
;; A control character is not a plain character.
(test-assert (not (self-inserting? "C-@")))
(test-assert (not (self-inserting? "C-i")))
(test-assert (not (self-inserting? "C-m")))
(test-assert (not (self-inserting? "C-t")))
(test-assert (not (self-inserting? "C-_")))
;; DEL is not self-inserting either - it is `delete-backward-char'.
(test-assert (not (self-inserting? "DEL")))
;; --------------------------------------------------
;; A modified event is not a plain character, and a char table cannot even
;; be indexed by one.
(test-assert (not (self-inserting? "M-@")))
(test-assert (not (self-inserting? "M-m")))
(test-assert (not (self-inserting? "C-M-@")))
(test-assert (not (self-inserting? "C-M-m")))
;; --------------------------------------------------
;; Neither is a key of more than one event: that is a prefix.
(test-assert (not (self-inserting? "M-m C-c")))
(test-assert (not (self-inserting? "C-m C-c")))
;; --------------------------------------------------
;; **A char table is consulted before the parent**, which is where it sits
;; in the map the C builds - so a *bound* key still wins over it, and a key
;; the map does not bind falls to it rather than to the parent.
(define sil-bound (keymap '*sil-bound*))
(set-keymap-char-table! sil-bound (self-insert-char-table sil-command))
(define-key sil-bound (kbd "q") 'quit-command)
(test-eq "a bound key beats the char table"
  'quit-command (%keymap-lookup sil-bound (kbd "q")))
(test-eq "an unbound printing character takes the char table"
  sil-command (%keymap-lookup sil-bound (kbd "z")))

;; ------------------------------------------------------------------
;; `key-description' and `single-key-description' - `keymap.c:2092' and
;; `:2307', what the `is undefined' message and M-x's help are written
;; with. Emacs 31.1's own answers, measured.

(test-equal "the description of a chord" "C-x C-c" (key-description (kbd "C-x C-c")))
(test-equal "a string is a sequence of characters, not a description"
  "C - x SPC C - f" (key-description "C-x C-f"))
(test-equal "a control character" "C-a" (key-description (kbd "C-a")))
(test-equal "a named key is bracketed" "<left>" (key-description (kbd "<left>")))
(test-equal "RET and TAB and SPC have names" "RET" (key-description (kbd "RET")))
(test-equal "..." "TAB" (key-description (kbd "TAB")))
(test-equal "..." "SPC" (key-description (kbd "SPC")))
(test-equal "and DEL" "DEL" (key-description (kbd "DEL")))
(test-equal "ESC in a sequence is the *meta* prefix for the next event"
  "M-l" (key-description (vector 27 108)))

;; ------------------------------------------------------------------
;; The reverse lookup `M-x''s help asks for

;; `test-equal' and not `test-eq': the answer is a *fresh* list built by
;; the walk, as Emacs's `where-is-internal' builds a fresh sequence - only
;; its contents are the key.
(test-equal "the key a binding is reached by"
  C-c_C-c (keymap-lookup-binding-key km el:comint-interrupt-subjob))
(test-assert "and #f for one that is not there"
  (not (keymap-lookup-binding-key km 'no-such-command)))

;; -------------------------------------------------------------------------------------------------
;; The modal lookup state - `read_key_sequence''s walk, one event at a time
;;
;; It lives in `keyboard.sld' because it is `keyboard.c''s. A step looks one
;; event up in the state's keymaps, in precedence order; a *keymap* answer
;; means the sequence is a prefix and the next event is looked up in it;
;; anything else is the command and the chord ends.

(define modal #f)

(define (reset-modal! m)
  (set! modal (new-modal-lookup-state m)))

(define (lookup-modal! key)
  (let*((event (car (keymap-index key)))
        (result #f)
        (keep
         (modal-lookup-state-step!
          modal event
          (lambda (key-index action)          ; do action
            (set! result (list 'action (force key-index) action)))
          (lambda (key-index next-km)         ; do wait next
            (set! result (list 'waiting (force key-index))))
          (lambda (key-index)                 ; do fail lookup
            (set! result (list 'fail key-index))))))
    (cons keep result)))

(reset-modal! km)
(test-assert (modal-lookup-state-type? modal))

(reset-modal! km)
(test-equal '(#t waiting (3))
  (lookup-modal! (kbd "C-c")))

(test-equal (list #f 'action '(3 3) el:comint-interrupt-subjob)
  (lookup-modal! (kbd "C-c")))

(reset-modal! km)
(test-equal (list #f 'action (list 134217752) el:eval-defun)
  (lookup-modal! (kbd "C-M-x")))

(reset-modal! km)
(test-equal '(#f fail (17))
  (lookup-modal! (kbd "C-q")))

(reset-modal! km)
;; An undefined sequence ends the chord, and the pending prefix goes with
;; it: `C-c' is a prefix, and `C-c z' names nothing.
(test-equal '(#t waiting (3))
  (lookup-modal! (kbd "C-c")))
(test-equal '(#f fail (3 122))
  (lookup-modal! (kbd "z")))

(test-equal "the key sequence read so far is the stack, in order"
  '(3 122)
  (modal-lookup-state-key-index modal))

;; --------------------------------------------------
;; A *list* of keymaps is a precedence order, which is what the command
;; loop builds from the buffer's own map and then `global-map'.
;;
;; The first map that binds the key wins and one that does not falls
;; through to the next.

(define precedence-local  (keymap '*prec-local*))
(define precedence-global (keymap '*prec-global*))
(define-key precedence-local (kbd "C-a") el:local-command)
(define-key precedence-global (kbd "C-a") el:global-command)
(define-key precedence-global (kbd "C-f") el:global-command)

(test-equal "the first map's binding wins"
  el:local-command
  (%keymap-lookup (car (modal-lookup-state-keymaps
                       (new-modal-lookup-state
                        (list precedence-local precedence-global))))
                 (kbd "C-a")))

(reset-modal! (list precedence-local precedence-global))
(test-equal (list #f 'action '(1) el:local-command)
  (lookup-modal! (kbd "C-a")))

(reset-modal! (list precedence-local precedence-global))
(test-equal "a key the first map leaves unbound falls to the second"
  (list #f 'action '(6) el:global-command)
  (lookup-modal! (kbd "C-f")))

(test-assert "a list of keymaps makes a state"
  (modal-lookup-state-type?
   (new-modal-lookup-state (list precedence-local precedence-global))))

(test-assert "no keymap at all is refused"
  (guard (e (#t #t)) (new-modal-lookup-state '()) #f))

;; -------------------------------------------------------------------------------------------------
;;
;; `map-keymap' - `keymap.c''s walk, in the map's OWN ORDER. Emacs's sparse
;; keymap is an alist and `store_in_keymap' puts a new binding at its front,
;; which is what gives a menu bar a defined order; the hash this tree keeps
;; for lookup had no order at all until the record gained `keymap-order'.
;;
;; Every expectation below is `emacs -Q --batch''s own answer for the same
;; definitions.

(define (map-keymap-pairs keymap)
  (let ((out '()))
    (map-keymap (lambda (event def)
                  (set! out (append out (list (list event def)))))
                keymap)
    out))

(define (map-keymap-internal-pairs keymap)
  (let ((out '()))
    (map-keymap-internal (lambda (event def)
                           (set! out (append out (list (list event def)))))
                         keymap)
    out))

(test-equal "map-keymap visits newest first: c, b, a"
  '((99 fc) (98 fb) (97 fa))
  (let ((m (make-sparse-keymap)))
    (define-key m (kbd "a") 'fa)
    (define-key m (kbd "b") 'fb)
    (define-key m (kbd "c") 'fc)
    (map-keymap-pairs m)))

(test-equal "a redefinition keeps its first position"
  '((98 fb) (97 fa2))
  (let ((m (make-sparse-keymap)))
    (define-key m (kbd "a") 'fa)
    (define-key m (kbd "b") 'fb)
    (define-key m (kbd "a") 'fa2)
    (map-keymap-pairs m)))

(test-equal "map-keymap includes a parent's bindings, after its own"
  '((98 cb) (98 pb) (97 pa))
  (let ((parent (make-sparse-keymap))
        (child (make-sparse-keymap)))
    (define-key parent (kbd "a") 'pa)
    (define-key parent (kbd "b") 'pb)
    (define-key child (kbd "b") 'cb)
    (set-keymap-parent child parent)
    (map-keymap-pairs child)))

(test-assert "map-keymap-internal stops at the parent and answers it"
  (let ((parent (make-sparse-keymap))
        (child (make-sparse-keymap)))
    (define-key parent (kbd "a") 'pa)
    (define-key child (kbd "b") 'cb)
    (set-keymap-parent child parent)
    (and (eq? parent (map-keymap-internal (lambda (event def) #f) child))
         (equal? '((98 cb)) (map-keymap-internal-pairs child)))))

;; -------------------------------------------------------------------------------------------------
;;
;; `accessible-keymaps` and `get_keyelt` - `keymap.c:2010`, `:681`
;;
;; These two are what `where-is-internal` is built on, and
;; `where-is-internal` is what makes a menu show "C-x C-f" beside "Visit
;; New File...". The order of `accessible-keymaps` is not incidental:
;; "the first key that runs the command" means the first in *this* list.
;; -------------------------------------------------------------------------------------------------

(test-equal "accessible-keymaps starts with the empty prefix"
  '#()
  (car (car (accessible-keymaps (make-sparse-keymap) #f))))

(test-equal "and lists a prefix's map next, shortest first"
  ;; `C-f` inside the prefix is a *command*, not a keymap, so it makes no
  ;; entry of its own - `accessible_keymaps_1` only follows keymaps. The
  ;; command is found by `where_is_internal_1`, which walks the map.
  '(#() #(24))
  (let ((top (make-sparse-keymap))
        (sub (make-sparse-keymap)))
    (define-key top (kbd "C-x") sub)
    (define-key sub (kbd "C-f") 'find-file)
    (map (lambda (entry) (car entry))
         (accessible-keymaps top #f))))

(test-equal "the hierarchy is reached to any depth"
  '(#(24) #(24 6))
  (let ((a (make-sparse-keymap))
        (b (make-sparse-keymap))
        (c (make-sparse-keymap)))
    (define-key a (kbd "C-x") b)
    (define-key b (kbd "C-f") c)
    (define-key c (kbd "C-a") 'deep)
    (map (lambda (entry) (car entry))
         (cdr (accessible-keymaps a #f)))))

;; A keymap that reaches itself would make the walk endless; the C's
;; "Look for and break cycles" refuses the second visit.
(test-equal "a map bound under itself is visited once"
  1
  (let ((self (make-sparse-keymap)))
    (define-key self (kbd "a") self)
    (length (filter (lambda (entry) (eq? (cdr entry) self))
                    (accessible-keymaps self #f)))))

(test-equal "get_keyelt unwraps a menu bar item's name"
  'the-map
  (get-keyelt (cons "File" 'the-map) #f))

(test-equal "get_keyelt unwraps a menu-item's definition"
  'save-buffer
  (get-keyelt '(menu-item "Save" save-buffer :help "Save the buffer") #f))

(test-equal "get_keyelt leaves an ordinary binding alone"
  'save-buffer
  (get-keyelt 'save-buffer #f))

;; `append_key` (`keymap.c:1456`) is `(vconcat key_sequence (list key))`,
;; and `vconcat` is `fns.c:750`'s.
(test-equal "append-key puts one event on the end"
  '#(24 6 102)
  (append-key '#(24 6) 102))

(test-equal "vconcat concatenates lists, vectors and strings"
  '#(1 2 3 4 5)
  (vconcat '(1 2) '#(3 4) "\x05"))

;; -------------------------------------------------------------------------------------------------
;;
;; **A `menu-item`'s `:filter`** (`get_keyelt`'s `QCfilter` arm,
;; `keymap.c:700`). `access_keymap_1` always asks `get_keyelt (val, true)`,
;; so the filter runs on every lookup - that is how `electric-pair-mode`'s
;; DEL falls through to the global binding when point is not between a
;; pair.
;; -------------------------------------------------------------------------------------------------

(test-assert "a menu-item's :filter is applied on lookup"
  (let* ((map (make-sparse-keymap))
         (command (lambda () 'ran))
         (binding (list 'menu-item "" command
                        ':filter (lambda (def) (if #t def #f)))))
    (define-key map (kbd "DEL") binding)
    (eq? (%keymap-lookup map (kbd "DEL")) command)))

(test-assert "a declined :filter falls through to the parent"
  (let* ((parent (make-sparse-keymap))
         (child (make-sparse-keymap))
         (fallback (lambda () 'fallback)))
    (define-key parent (kbd "DEL") fallback)
    (set-keymap-parent child parent)
    (define-key child (kbd "DEL")
      (list 'menu-item "" (lambda () 'pair)
            ':filter (lambda (def) #f)))
    (eq? (%keymap-lookup child (kbd "DEL")) fallback)))

;; A filter written as a *form* rather than a procedure goes through the
;; evaluator seam, exactly as `menu_item_eval_property` evaluates
;; `(FILTER 'DEF)`.
(test-assert "a form :filter is evaluated through the seam"
  (let* ((map (make-sparse-keymap))
         (command (lambda () 'ran))
         (seen #f))
    (define-key map (kbd "DEL")
      (list 'menu-item "" command ':filter 'my-filter))
    (parameterize ((*menu-item-eval-property-function*
                    (lambda (form) (set! seen form) #t)))
      (eq? (%keymap-lookup map (kbd "DEL")) command))
    (equal? seen (list 'my-filter (list 'quote command)))))

(test-end "schemacs_keymap")

;;------------------------------------------------------------------
;; `copy-keymap' (`keymap.c:1018') - added for compile.el's toolbar map.
;; The copy has the same definitions, and changing either side leaves
;; the other alone; a subkeymap and the parent are copied recursively.
;; Measured shapes on Emacs 31.1 (its `copy-keymap' shares nothing that
;; is a keymap).
(test-begin "schemacs_keymap_copy")

(define copy-orig (make-sparse-keymap))
(define copy-sub (make-sparse-keymap))
(define copy-parent (make-sparse-keymap))
(define (copy-cmd) 'orig)
(define (copy-cmd-2) 'new)
(define-key copy-orig (kbd "a") copy-cmd)
(define-key copy-orig (kbd "C-c") copy-sub)
(define-key copy-sub (kbd "b") copy-cmd)
(define-key copy-parent (kbd "p") copy-cmd)
(set-keymap-parent copy-orig copy-parent)
(define copy-copy (copy-keymap copy-orig))

(test-equal "an ordinary binding is in the copy"
            copy-cmd (%keymap-lookup copy-copy (kbd "a")))
(test-equal "the parent is copied, so its binding is reachable"
            copy-cmd (%keymap-lookup copy-copy (kbd "p")))
(test-equal "a subkeymap is copied, so its binding is reachable"
            copy-cmd (%keymap-lookup copy-copy (kbd "C-c b")))
(test-assert "the copied parent is a different object"
             (not (eq? (keymap-parent copy-copy) copy-parent)))
(test-assert "the copied subkeymap is a different object"
             (not (eq? (%keymap-lookup copy-copy (kbd "C-c")) copy-sub)))

(define-key copy-copy (kbd "a") copy-cmd-2)
(define-key (%keymap-lookup copy-copy (kbd "C-c")) (kbd "b") copy-cmd-2)
(define-key (keymap-parent copy-copy) (kbd "q") copy-cmd-2)

(test-equal "changing the copy's own binding leaves the original"
            copy-cmd (%keymap-lookup copy-orig (kbd "a")))
(test-equal "changing the copied subkeymap leaves the original subkeymap"
            copy-cmd (%keymap-lookup copy-sub (kbd "b")))
(test-equal "changing the copied parent leaves the original parent"
            #f (%keymap-lookup copy-parent (kbd "q")))
(test-equal "the copy holds the change"
            copy-cmd-2 (%keymap-lookup copy-copy (kbd "q")))

(test-end "schemacs_keymap_copy")

;;------------------------------------------------------------------
;; `make-composed-keymap' (`subr.el:1330'; placed in `keymap.scm'' because
;; it needs `keymapp'). Its answer is Emacs's list keymap
;; `(keymap MAPS... PARENT...)`, which `access-keymap` walks in order.
;; Measured on Emacs 31.1: every lookup below answers the same command as
;; the map that owns the binding, and a missing key answers nil.
;;------------------------------------------------------------------
(test-begin "schemacs_keymap_composed")
(let* ((m1 (make-sparse-keymap))
       (m2 (make-sparse-keymap))
       (parent (make-sparse-keymap))
       (one (lambda () 'one))
       (bee (lambda () 'bee))
       (see (lambda () 'see)))
  (define-key m1 (kbd "C-c a") one)
  (define-key m2 (kbd "C-c a") (lambda () 'two))
  (define-key m2 (kbd "C-c b") bee)
  (define-key parent (kbd "C-c c") see)
  (let ((c1 (make-composed-keymap (list m1 m2)))
        (c2 (make-composed-keymap (list m1) parent))
        (c3 (make-composed-keymap m2)))
    (test-assert "a composed keymap is a keymap" (keymapp c1))
    (test-eq "the first map's binding wins" one
             (%keymap-lookup c1 (kbd "C-c a")))
    (test-eq "the second map is consulted after it" bee
             (%keymap-lookup c1 (kbd "C-c b")))
    (test-eq "a parent is consulted after the maps" see
             (%keymap-lookup c2 (kbd "C-c c")))
    (test-eq "a single map may be given unwrapped" bee
             (%keymap-lookup c3 (kbd "C-c b")))
    (test-equal "a key in none of them is nil" #f
                (%keymap-lookup c1 (kbd "C-c z")))
    ;; The shape itself, so a change in representation is visible here.
    (test-eq "the list keymap's first element is the keymap marker"
             'keymap (car c1))
    (test-eq "its elements are the maps in order" m1 (car (cdr c1)))
    (test-eq "the record parent is appended as a keymap element"
             parent (car (cddr c2)))))
(test-end "schemacs_keymap_composed")

(test-begin "schemacs_keymap_keymap_el")
;; `keymap.el`'s string-key API. Every expectation is Emacs 31.1's own,
;; measured with `emacs -Q --batch' on the same keymaps.
(test-equal "key-parse of C-x" #(24) (key-parse "C-x"))
(test-equal "key-parse of C-x C-f" #(24 6) (key-parse "C-x C-f"))
(test-equal "key-parse of a named key" #(kp-equal)
            (key-parse "<kp-equal>"))
(let ((m (make-sparse-keymap)))
  (keymap-set m "l" 'foo)
  (test-eq "keymap-set binds a string key" 'foo (keymap-lookup m "l"))
  (test-eq "the same binding, asked in C terms" 'foo
           (lookup-key m (kbd "l"))))
(let ((m (make-sparse-keymap)))
  (keymap-set m "<kp-equal>" "=")
  (test-equal "a string DEFINITION is parsed into a key"
              #(61) (lookup-key m (kbd "<kp-equal>"))))
(let ((spec (make-sparse-keymap))
      (remap (make-sparse-keymap)))
  (define-key spec (kbd "a") 'self-insert-command)
  (define-key remap (vector 'remap 'self-insert-command) 'undefined)
  (parameterize ((*current-keymap* remap))
    (test-eq "a remapped command is what keymap-lookup answers"
             'undefined (keymap-lookup spec "a"))
    (test-eq "NO-REMAP answers the binding as made"
             'self-insert-command (keymap-lookup spec "a" #f #t))))
(test-equal "an unbound key is nil"
            #f (keymap-lookup (make-sparse-keymap) "z"))
(test-assert "KEYMAP and POSITION together signal"
             (guard (e (#t #t))
               (keymap-lookup (make-sparse-keymap) "a" #f #f 1)
               #f))
(test-end "schemacs_keymap_keymap_el")

(test-begin "schemacs_keymap_define_keymap")
;; `keymap.el`'s keymap builders. Every expectation is Emacs 31.1's own,
;; measured with `emacs -Q --batch' on the same calls.
(test-eq "a plain pair"
         'foo (lookup-key (define-keymap "C-g" 'foo) (kbd "C-g")))
(test-eq ":parent is inherited"
         'g (let ((p (define-keymap "C-g" 'g)))
              (lookup-key (define-keymap ':parent p "C-u" 'u) (kbd "C-g"))))
(test-equal "a string DEFINITION is parsed"
            #(7) (lookup-key (define-keymap "x" "C-g") (kbd "x")))
(defvar-keymap test-km-var :doc "doc" "C-t" 'show)
(test-equal "defvar-keymap defines the variable and its doc"
            (list 'show "doc")
            (list (lookup-key test-km-var (kbd "C-t"))
                  (get 'test-km-var 'variable-documentation)))
(defvar-keymap test-km-quoted :doc "doc" "C-t" #'show)
(test-eq "defvar-keymap registers the variable's name"
  test-km-var (keymap-by-name 'test-km-var))
;; ^ GNU Emacs reaches the value through the obarray; a Scheme binding has
;; no symbol to read, so the label is the registry's key. Without it
;; Magit's section maps - all made with `defvar-keymap` - could not be
;; resolved from a section's `keymap` slot, and RET at their headings ran
;; the placeholder `magit-visit-thing`.

(test-eq "defvar-keymap stores a #'FOO definition as the symbol"
         'show (lookup-key test-km-quoted (kbd "C-t")))
(test-eq ":suppress binds the remap"
         'undefined
         (lookup-key (define-keymap ':suppress #t "a" 'self-insert-command)
                     (vector 'remap 'self-insert-command)))
(test-end "schemacs_keymap_define_keymap")

;; -------------------------------------------------------------------------------------------------
;; Full keymaps and prefix commands - `make-keymap` (`keymap.c:93`) and
;; `define-prefix-command` (`subr.el:1398`).
;;
;; A prefix command's keymap is stored as the symbol's function definition
;; and its value in Emacs; here *prefix-command-table* is the function
;; cell and the name registry the value. Every expectation below was
;; measured on Emacs 31.1 with `emacs -Q --batch` first - the command
;; there was `forward-char`, and a fresh procedure is the same fact here.
;; -------------------------------------------------------------------------------------------------

(test-begin "schemacs_keymap_prefix_commands")

(define test-prefix-cmd (lambda () 'ran))

(test-eq "define-prefix-command answers the symbol"
         'km-test-prefix
         (define-prefix-command 'km-test-prefix "Km Test"))
(test-assert "and the symbol is a keymap" (keymapp 'km-test-prefix))
(test-eq "a symbol that names no prefix command is not a keymap"
         #f (keymapp 'km-no-such-prefix))

(let ((outer (make-sparse-keymap)))
  (define-key outer (kbd "C-c") 'km-test-prefix)
  (define-key 'km-test-prefix (kbd "a") test-prefix-cmd)
  (test-assert "the prefix key looks up to the keymap"
               (keymapp (lookup-key outer (kbd "C-c"))))
  (test-assert "and the whole chord looks up through it"
               (eq? (lookup-key outer (kbd "C-c a")) test-prefix-cmd)))

(define km-full (make-keymap "Km Full"))
(test-assert "make-keymap makes a keymap" (keymapp km-full))
(test-equal "with its prompt" "Km Full" (keymap-prompt km-full))

(let ((m (define-keymap ':full #t "C-c" test-prefix-cmd)))
  (test-assert "define-keymap :full is a full keymap" (keymapp m))
  (test-assert "and binds the pair"
               (eq? (lookup-key m (kbd "C-c")) test-prefix-cmd)))

(let ((sym (define-keymap ':prefix 'km-dk-prefix ':name "Km DK"
                          "a" test-prefix-cmd)))
  (test-eq ":prefix answers the symbol, as Emacs does" 'km-dk-prefix sym)
  (test-assert "the symbol is a keymap" (keymapp 'km-dk-prefix))
  (test-assert "the pair is bound in it"
               (eq? (lookup-key 'km-dk-prefix (kbd "a")) test-prefix-cmd))
  (test-equal "and :name is its prompt" "Km DK" (keymap-prompt 'km-dk-prefix)))

;; Emacs's `set-keymap-parent` follows a symbol and stores the *keymap*:
;; measured, `(keymap-parent m)` is a keymap after a symbol argument.
(let ((child (make-sparse-keymap)))
  (set-keymap-parent child 'km-test-prefix)
  (test-assert "set-keymap-parent resolves a symbol to the keymap"
               (keymapp (keymap-parent child)))
  (test-assert "so the child inherits the prefix's bindings"
               (eq? (lookup-key child (kbd "a")) test-prefix-cmd)))

;; `make-composed-keymap` stores its MAPS as given (Emacs keeps the
;; symbol), and the walk resolves it - `access_keymap_1`'s
;; `get_keymap`.
(let ((composed (make-composed-keymap 'km-test-prefix)))
  (test-assert "a composed map resolves a symbol member"
               (eq? (lookup-key composed (kbd "a")) test-prefix-cmd)))

(test-end "schemacs_keymap_prefix_commands")
