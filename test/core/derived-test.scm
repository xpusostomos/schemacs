(import
 (only (schemacs undo) record-insert record-delete text-editor-undo-boundary! text-editor-undo-disable! text-editor-undo-enable! text-editor-undo-recording? *undo-limit* undo-insertion-entry? undo-deletion-entry? undo-modified-entry? *point-before-last-command-or-undo* *buffer-before-last-command-or-undo*)
 (only (schemacs insdel) *after-change-functions* signal-after-change *text-property-offset-function* invalidate-buffer-caches)
 (only (schemacs fns) %count-lines)
 (scheme base)
 (scheme char)
 
 (schemacs buffer)
 (schemacs simple)
 (schemacs core derived)
 (prefix (schemacs keymap) km:)
 (only (schemacs keymap) keymap-index %keymap-lookup)
 (only (schemacs buffer) current-local-map allocate-buffer bufferp buffer-pt buffer-beg buffer-z text-editor-buffer-name set!text-editor-buffer-name text-editor-file-name set!text-editor-file-name buffer-modified-p set-buffer-modified-p buffer-read-only? set!buffer-read-only text-editor-text-props set!text-editor-text-props *inhibit-read-only* *buffer-visited-file-modtime-function* buffer-modified-tick buffer-chars-modified-tick text-editor-cache-long-scans set!text-editor-cache-long-scans show-text-editor text-editor-undo-list set!text-editor-undo-list)
 (only (schemacs keymap) define-key)
 (only (schemacs symbol-props) get)
 (only (schemacs command) command-record-named)
 (only (schemacs subr) make-syntax-table)
 (only (schemacs syntax) syntax-table)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 )

;; The mode machinery: `define-derived-mode' and the names it makes
;; (`derived.el'), the buffer-local `major-mode' and `mode-name' and
;; `kill-all-local-variables' (`buffer.c'), and `special-mode'
;; (`simple.el'). What is asserted is the state a mode leaves behind,
;; which is what every later feature - the mode line, dired, the buffer
;; list - reads.

(test-begin "derived")

(define (in-buffer thunk)
  (parameterize ((*current-buffer* (get-buffer-create "*mode-test*")))
    (thunk)))

;; ------------------------------------------------------------------
;; the names

;; `derived-mode-map-name' and its three siblings turn a mode's symbol
;; into the names Emacs gives its parts.
(test-equal "map name" 'foo-mode-map (derived-mode-map-name 'foo-mode))
(test-equal "hook name" 'foo-mode-hook (derived-mode-hook-name 'foo-mode))
(test-equal "syntax table name" 'foo-mode-syntax-table
  (derived-mode-syntax-table-name 'foo-mode))
(test-equal "abbrev table name" 'foo-mode-abbrev-table
  (derived-mode-abbrev-table-name 'foo-mode))

;; ------------------------------------------------------------------
;; a buffer's mode, and `kill-all-local-variables'

(test-equal "a fresh buffer is Fundamental" 'fundamental-mode
  (in-buffer (lambda () (major-mode))))
(test-equal "and says so" "Fundamental" (in-buffer (lambda () (mode-name))))

(test-assert "kill-all-local-variables clears the buffer's own slots"
  (in-buffer
   (lambda ()
     (set-buffer-local-value! (current-buffer) 'some-slot 42)
     (set!major-mode 'foo-mode)
     (kill-all-local-variables)
     (and (eq? 'fundamental-mode (major-mode))
          (not (buffer-local-value (current-buffer) 'some-slot #f))))))

;; ------------------------------------------------------------------
;; `define-derived-mode'

(define test-mode-map (km:keymap '*test-mode-map*))
(define test-mode-hook '())
(define test-mode-ran #f)

(define-derived-mode (test-mode #f "Test" test-mode-map test-mode-hook)
  "A mode defined only to be looked at."
  (set! test-mode-ran #t))

(test-assert "the mode sets major-mode, mode-name and the keymap"
  (in-buffer
   (lambda ()
     (set! test-mode-ran #f)
     (test-mode)
     (and (eq? 'test-mode (major-mode))
          (string=? "Test" (mode-name))
          (eq? test-mode-map (current-local-map))
          test-mode-ran))))

;; a mode's own hook runs. The hook is the list the mode was defined
;; with - Emacs names a *variable* here and reads it, and a Scheme
;; variable is what stands in for one - so it is the list that is set.
(define test-mode-hook-ran #f)
(test-assert "the mode runs its own hook"
  (in-buffer
   (lambda ()
     (set! test-mode-ran #f)
     (set! test-mode-hook-ran #f)
     (set! test-mode-hook (list (lambda () (set! test-mode-hook-ran #t))))
     (test-mode)
     (set! test-mode-hook '())
     (and test-mode-ran test-mode-hook-ran))))

;; ------------------------------------------------------------------
;; `special-mode'

(test-equal "special-mode names itself" "Special"
  (in-buffer (lambda () (special-mode) (mode-name))))
(test-equal "and sets major-mode" 'special-mode
  (in-buffer (lambda () (special-mode) (major-mode))))
;; "These modes usually use read-only buffers" - the one thing its body
;; does is `(setq buffer-read-only t)'.
(test-assert "and makes the buffer read-only"
  (in-buffer (lambda () (special-mode) (buffer-read-only? (current-buffer)))))
(test-assert "and installs its keymap"
  (in-buffer (lambda () (special-mode)
               (eq? special-mode-map (current-local-map)))))

;; ------------------------------------------------------------------
;; inheritance

;; A child mode's keymap takes the parent mode's as its *parent*, which
;; is Emacs's `(unless (keymap-parent ,map) (set-keymap-parent ,map
;; (current-local-map)))'. The bindings stay a *link*: what the parent
;; has is reachable through the child, and the child's own bindings
;; shadow it.
(define-key special-mode-map (list #\g) 'parent-key)
(define child-mode-map (km:keymap '*child-mode-map*))
(define child-mode-hook '())
(define-derived-mode (child-mode special-mode "Child" child-mode-map
                                  child-mode-hook))
(define-key child-mode-map (list #\c) 'child-key)

;; `derived.el`'s "Identify special modes" step (`derived.el:263`): a
;; child inherits its parent's `mode-class' property. Emacs copies it
;; inside the mode function - after the parent has run - so it is there
;; once the mode is invoked, not when it is defined.
(test-equal "a derived mode inherits its parent's mode-class"
  (list 'special #f 'special)
  (in-buffer
   (lambda ()
     (let ((before (get 'child-mode 'mode-class)))
       (child-mode)
       (list (get 'special-mode 'mode-class) before
             (get 'child-mode 'mode-class))))))

(test-assert "a derived mode's keymap has the parent's as its parent"
  (in-buffer
   (lambda ()
     (child-mode)
     (eq? (current-local-map) child-mode-map))))

(test-assert "the parent's bindings are reachable through the child"
  (in-buffer
   (lambda ()
     (child-mode)
     (and (eq? 'parent-key
               (km:%keymap-lookup child-mode-map
                                 (km:keymap-index (list #\g))))
          (eq? 'child-key
               (km:%keymap-lookup child-mode-map
                                 (km:keymap-index (list #\c))))))))

(test-assert "and the parent mode's own name is replaced, not inherited"
  (in-buffer (lambda () (child-mode)
               (and (eq? 'child-mode (major-mode))
                    (string=? "Child" (mode-name))))))

;; ------------------------------------------------------------------
;; `derived-mode-p' and the parentage (`subr.el:2984-3160')
;;
;; Every expectation is Emacs 31.1's: the same two modes defined with
;; `define-derived-mode', then `(derived-mode-p ...)' and
;; `(derived-mode-all-parents ...)' asked there.

(test-equal "the parent chain starts with the mode itself"
  '(child-mode special-mode)
  (derived-mode-all-parents 'child-mode))
(test-equal "a mode with no parent is its own only parent"
  '(special-mode)
  (derived-mode-all-parents 'special-mode))
(test-equal "`provided-mode-derived-p' answers the mode it matched"
  'special-mode
  (provided-mode-derived-p 'child-mode '(text-mode special-mode)))
(test-assert "and #f when nothing matches"
  (not (provided-mode-derived-p 'child-mode 'text-mode)))
(test-assert "the current mode is derived from its parent"
  (in-buffer (lambda () (child-mode) (derived-mode-p 'special-mode))))
(test-assert "and from itself"
  (in-buffer (lambda () (child-mode) (derived-mode-p 'child-mode))))
(test-assert "but not from an unrelated mode"
  (in-buffer (lambda () (child-mode) (not (derived-mode-p 'text-mode)))))
(test-assert "the deprecated list form is still a list"
  (in-buffer (lambda () (child-mode) (derived-mode-p 'text-mode 'special-mode))))

(test-assert "`derived-mode-set-parent' replaces a parent and flushes the cache"
  (begin
    (derived-mode-set-parent 'child-mode2 'special-mode)
    (let ((before (derived-mode-all-parents 'child-mode2)))
      (derived-mode-set-parent 'child-mode2 'text-mode)
      (and (equal? before '(child-mode2 special-mode))
           (equal? (derived-mode-all-parents 'child-mode2)
                   '(child-mode2 text-mode))))))

(test-assert "`derived-mode-add-parents' keeps the parent and adds one"
  (begin
    (derived-mode-set-parent 'child-mode3 'special-mode)
    (derived-mode-add-parents 'child-mode3 '(text-mode))
    ;; Emacs: `(derived-mode-add-parents 'xx '(text-mode))' then
    ;; `(derived-mode-all-parents 'xx)' is `(xx special-mode text-mode)' -
    ;; the main parent's chain first, the extra one's after it.
    (equal? (derived-mode-all-parents 'child-mode3)
            '(child-mode3 special-mode text-mode))))

(test-end "derived")

;; ------------------------------------------------------------------
;; :after-hook
;;
;; Emacs's ordering, measured: the body runs inside `delay-mode-hooks`,
;; `run-mode-hooks` runs the mode's hook, and then the after-hook.
;; `(body hook after)` is `emacs -Q --batch`'s answer.

(test-begin "derived_after_hook")
(define *after-hook-log* '())
(define after-hook-test-map (km:make-sparse-keymap))
(define after-hook-test-hook '())
(define-derived-mode (after-hook-test-mode fundamental-mode "AfterHook"
                                           after-hook-test-map
                                           after-hook-test-hook)
  "A mode whose after-hook is the test."
  :after-hook (set! *after-hook-log* (cons 'after *after-hook-log*))
  (set! *after-hook-log* (cons 'body *after-hook-log*)))
(set! after-hook-test-hook
      (list (lambda () (set! *after-hook-log* (cons 'hook *after-hook-log*)))))
(in-buffer (lambda () (after-hook-test-mode)))
(test-equal "body, then the mode hook, then the after-hook"
            '(body hook after)
            (reverse *after-hook-log*))
(test-end "derived_after_hook")

;; ------------------------------------------------------------------
;; buffer-match-p's `not': the cdr is a *list* of conditions and the
;; negation is over the OR of them (`subr.el:8020`). The port passed the
;; list to the single-condition test, which asked `case' about a cons and
;; answered nil - so every `(not ...)' was true. `show-paren-predicate`'s
;; default is `(not (derived-mode . special-mode))`, and it held in the
;; special-mode buffers it exists to exclude - which is how this was
;; found.
;;
;; Every answer below is `emacs -Q --batch''s.

(test-begin "derived_buffer_match")

(let ((special (get-buffer-create "*bm-special*"))
      (fundamental (get-buffer-create "*bm-fundamental*")))
  (set-buffer-local-value! special 'major-mode 'special-mode)
  (set-buffer-local-value! fundamental 'major-mode 'fundamental-mode)
  (test-equal "not derived-mode: special" #f
              (buffer-match-p '(not (derived-mode . special-mode)) special))
  (test-equal "not derived-mode: fundamental" #t
              (buffer-match-p '(not (derived-mode . special-mode))
                              fundamental))
  (test-equal "not major-mode: special" #f
              (buffer-match-p '(not (major-mode . special-mode)) special))
  (test-equal "not major-mode: fundamental" #t
              (buffer-match-p '(not (major-mode . special-mode))
                              fundamental))
  (test-equal "and with not: special" #t
              (buffer-match-p '(and (derived-mode . special-mode)
                                    (not (derived-mode . text-mode)))
                              special))
  (test-equal "and with not: fundamental" #f
              (buffer-match-p '(and (derived-mode . special-mode)
                                    (not (derived-mode . text-mode)))
                              fundamental))
  (test-equal "not of or: special" #t
              (buffer-match-p '(not (or (major-mode . fundamental-mode)))
                              special))
  (test-equal "not of or: fundamental" #f
              (buffer-match-p '(not (or (major-mode . fundamental-mode)))
                              fundamental)))

(test-end "derived_buffer_match")

;; ------------------------------------------------------------------
;; the keyword arguments - `derived.el's `:group', `:syntax-table',
;; `:after-hook' and `:interactive'

(test-begin "derived_keywords")

(define kw-map (km:make-sparse-keymap))
(define kw-hook (make-parameter '()))
(define kw-log '())
(define kw-syntax (make-syntax-table))

(define-derived-mode (kw-keywords-mode #f "KW" kw-map kw-hook #f)
  "A mode using every keyword."
  :group 'kw-group
  :syntax-table kw-syntax
  :after-hook (set! kw-log (cons 'after kw-log))
  (set! kw-log (cons 'body kw-log)))

(define-derived-mode (kw-not-interactive-mode #f "KW2" kw-map kw-hook)
  "A mode that is not a command."
  :interactive #f
  (set! kw-log (cons 'plain-body kw-log)))

(define-derived-mode (kw-no-keywords-mode #f "KW3" kw-map kw-hook)
  "A mode with no keywords."
  (set! kw-log (cons 'no-keyword-body kw-log)))

;; the mode hook runs before the after-hook, as Emacs's delayed
;; after-hook functions do, and the body runs first of all
(kw-hook (list (lambda () (set! kw-log (cons 'hook kw-log)))))
(in-buffer
 (lambda ()
   (kw-keywords-mode)
   (test-equal "body, then hook, then after"
               '(after hook body)
               (list (car kw-log) (cadr kw-log) (caddr kw-log)))
   (test-equal "the syntax table keyword" kw-syntax (syntax-table))
   (test-equal "the group keyword" 'kw-group
               (get 'kw-keywords-mode 'custom-mode-group))
   (kw-not-interactive-mode)
   (test-assert "interactive nil body ran" (memq 'plain-body kw-log))))

;; a `:interactive nil' mode is not registered as a command; the
;; default is registered
(test-equal "interactive nil is not a command" #f
            (command-record-named "kw-not-interactive-mode"))
(test-assert "the default is a command"
             (command-record-named "kw-keywords-mode"))
(test-assert "a keyword-less mode is a command"
             (command-record-named "kw-no-keywords-mode"))

(test-end "derived_keywords")
