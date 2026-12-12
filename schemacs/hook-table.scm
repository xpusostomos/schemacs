(define-library (schemacs hook-table)
  ;; A name index for hooks. This library has no Emacs counterpart: in GNU
  ;; Emacs a hook is a symbol whose value cell holds the list of
  ;; functions, so `(run-hooks 'foo-hook)`, `(add-hook 'foo-hook fn)` and
  ;; `(symbol-value 'foo-hook)` all reach it through the obarray. This
  ;; tree's hooks are parameters (or plain lists) held by their library,
  ;; and a parameter object has no name, so code that is *handed a name at
  ;; run time* - Magit's Git hooks arrive from a shell script through
  ;; emacsclient as a string - has nothing to resolve it with.
  ;;
  ;; This leaf is that resolution and nothing else: a strong table from
  ;; the Emacs hook symbol to a getter, an optional setter and the
  ;; parameter object when there is one. It is deliberately **not** a
  ;; second store - the getter reads the hook where it already lives - so
  ;; `parameterize`, `add-hook` and a buffer-local half keep working
  ;; untouched.
  ;;
  ;; **A strong table, not a symbol property.** Guile's object properties
  ;; hold their values weakly (measured in this tree: a `custom-group'
  ;; stored that way vanished after a GC), which is why `get`/`put`
  ;; moved to a strong table of their own. A hook's getter is the thing
  ;; that must survive, so it is held strongly here.
  ;;
  ;; The getter and setter take the symbol as their argument, matching
  ;; Emacs's `symbol-value' and `set' (and `define-custom`'s recorded
  ;; reader/writer, which are `(lambda (symbol) ...)`). That is what lets
  ;; `define-custom` register a `:type 'hook` option with its own
  ;; accessors.
  ;;
  ;; The parameter, when there is one, is carried so a future
  ;; symbol-addressed `add-hook` can key the hook's buffer-local half -
  ;; that slot is keyed by the parameter object, not by the name.
  (import
    (scheme base)
    (only (guile) make-hash-table hashq-ref hashq-set! hashq-remove!))

  (export register-hook! unregister-hook!
          hook-name-bound? hook-name-value set-hook-name-value!
          hook-name-parameter hook-name-setter)

  (begin

    (define %hook-table (make-hash-table))

    (define (%entry name)
      ;; The entry for NAME, allowing Emacs's unstarred spelling for a
      ;; parameter named with the tree's stars (`dired-mode-hook` reaches
      ;; `*dired-mode-hook*`, and the reverse). The stars are this
      ;; tree's convention, not part of Emacs's name, so both spellings
      ;; must resolve or the index answers the wrong thing for 28 hooks.
      (or (hashq-ref %hook-table name)
          (let* ((string (symbol->string name))
                 (length (string-length string)))
            (if (and (> length 2)
                     (char=? (string-ref string 0) #\*)
                     (char=? (string-ref string (- length 1)) #\*))
                (hashq-ref %hook-table
                           (string->symbol (substring string 1 (- length 1))))
                (hashq-ref %hook-table
                           (string->symbol (string-append "*" string "*")))))))

    (define (register-hook! name getter . rest)
      "Index the hook NAME (an Emacs hook symbol) by GETTER.
GETTER is a procedure of the symbol answering the hook's current value.
The optional second argument is a setter of (SYMBOL VALUE), and the
optional third the hook's parameter object, when it has one."
      (hashq-set! %hook-table name
                  (vector getter
                          (if (pair? rest) (car rest) #f)
                          (if (and (pair? rest) (pair? (cdr rest)))
                              (cadr rest)
                              #f)))
      name)

    (define (unregister-hook! name)
      "Remove NAME from the hook index. The hook itself is untouched."
      (hashq-remove! %hook-table name)
      #f)

    (define (hook-name-bound? name)
      "Whether NAME is a registered hook name. Emacs's `boundp' for a hook."
      (and (%entry name) #t))

    (define (hook-name-value name)
      "The current value of the hook NAME, or #f when it is not registered."
      (let ((entry (%entry name)))
        (and entry ((vector-ref entry 0) name))))

    (define (set-hook-name-value! name value)
      "Set the hook NAME to VALUE through its registered setter.
Answers #f when the name is unknown or was registered without a setter."
      (let ((entry (%entry name)))
        (and entry
             (vector-ref entry 1)
             ((vector-ref entry 1) name value))))

    (define (hook-name-parameter name)
      "The parameter object behind the hook NAME, or #f.
A hook registered from a plain list has no parameter."
      (let ((entry (%entry name)))
        (and entry (vector-ref entry 2))))

    (define (hook-name-setter name)
      "The registered setter of the hook NAME, or #f.
A getter-only registration cannot be written through its name."
      (let ((entry (%entry name)))
        (and entry (vector-ref entry 1))))

  ))
