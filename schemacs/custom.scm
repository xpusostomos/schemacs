(define-library (schemacs custom)
  ;; This library mirrors GNU Emacs's `custom.el`: the *declaration* half
  ;; of Customize - `defcustom' and the `custom-declare-variable' it calls.
  ;;
  ;; **Why it is worth having without a Customize UI.** What `defcustom'
  ;; gives a variable over `defvar' is not the editing buffer; it is the
  ;; *record*: the value the variable is meant to have (`standard-value'),
  ;; the user's own value when they have set one (`saved-value'), the type,
  ;; the group, and a documented place to hang them. Emacs's own files are
  ;; written with `defcustom' for exactly that reason, so a port of an
  ;; Emacs file keeps its shape only if the form exists here.
  ;;
  ;; The properties live on the *symbol*, through `get' and `put' -
  ;; `fns.c`'s, which this tree keeps in `intervals.scm`.
  ;;
  ;; **Four departures, all named**:
  ;;
  ;;   1. **`custom-declare-variable' is handed the variable's reader and
  ;;      writer.** Emacs reaches a variable's value from its symbol
  ;;      (`symbol-value', `set') and a Scheme binding has no such
  ;;      reflection, so `define-custom' passes the two closures down and
  ;;      everything goes through them. **The variable itself is a
  ;;      parameter** - `(define *foo* (make-parameter standard))', read as
  ;;      `(*foo*)' - because Emacs's `defcustom' makes a *special*
  ;;      variable: ported Elisp `let`-binds options (`(let ((fill-column
  ;;      40)) ...)' is ordinary code), and a plain variable would make
  ;;      that `let` shadow lexically while the callee went on reading the
  ;;      global. The name carries the asterisks every parameter's name
  ;;      carries, per the convention in AGENTS.md.
  ;;
  ;;   2. **Elisp's keyword is written `:type' without a `#'.** In Elisp
  ;;      `:type' is a self-evaluating symbol; in Scheme `:type' is an
  ;;      unbound variable, so the keyword is written the way
  ;;      `define-minor-mode' writes `:lighter' - a bare `:type' in the
  ;;      declaration, which the macro reads as data.
  ;;
  ;;   3. **STANDARD is kept as a thunk.** Emacs stores the *form* in
  ;;      `standard-value' and `eval's it when it wants the standard value
  ;;      again; a `(lambda () standard)' has the same contract - it can be
  ;;      called again for the standard value - without `eval', and it
  ;;      keeps the expression's lexical scope, which Emacs's own
  ;;      `lexical-binding' branch goes to some trouble for.
  ;;
  ;;   4. **The variable is bound before `custom-declare-variable' runs.**
  ;;      Emacs lets `defvar' create it unbound and then initializes it;
  ;;      here the `define' in the macro's expansion has already given it
  ;;      STANDARD, and the initializer then sets it to what it already
  ;;      holds. The observable result is Emacs's: the value is STANDARD, a
  ;;      `:set' function is called with it exactly as
  ;;      `custom-initialize-reset' calls one, and `:get' is consulted
  ;;      first, as that initializer does.
  ;;
  ;; **`custom.el''s second half is NOT here.** Emacs keeps the theme
  ;; machinery - `define-theme', `custom-theme-set-faces' and
  ;; `-variables', `custom-push-theme', `load-theme'/'enable-theme'/
  ;; `disable-theme' - in the same file as `defcustom', but that half is
  ;; `(schemacs theme)` in this tree: its commands prompt with
  ;; `completing-read' and register with `M-x', so it has to sit *above*
  ;; the minibuffer and the keyboard, and this library sits below them
  ;; (`minibuffer' imports `simple', `simple' imports `custom'). The two
  ;; halves share `custom.el`'s seam and nothing else: this library
  ;; exports the `custom--' readers the theme half needs; the theme half
  ;; owns `custom-set-variables' and `custom-set-faces', which record
  ;; into the `user' theme. The departure from mirror-the-file is
  ;; deliberate and is named in `theme.scm`'s own header.
  ;;
  ;; **Not ported, each for want of a thing this tree does not have**: the
  ;; Customize buffers themselves (`customize-*', `cus-edit.el', the widget
  ;; library) and `cus-theme.el''s theme *editor*; `setopt'
  ;; (`custom-set-variables' is the theme half's, so `setopt' is the
  ;; spelling apart); and `custom-initialize-after-file-load' (it exists
  ;; for `after-load-functions', which this tree has not). **The delay
  ;; half IS here** - `custom-delayed-init-variables' and
  ;; `custom-initialize-delay' - because the same ordering problem a
  ;; dumped Emacs has appears without a dump: a `:set' that runs the
  ;; mode's *command* needs the command to exist, and a variable declared
  ;; in a low library is declared long before `simple.el` runs. `defgroup`
  ;; and its group machinery ARE here (`custom-declare-group`,
  ;; `custom-group-of-mode`), and `defface` is faces.scm's; the UI that
  ;; reads the group tree is what waits on the widget library.

  (import
    (scheme base)
    ;; `syntax-case' and friends, for `define-custom' below - the same
    ;; device `easy-mmode`'s `define-minor-mode' uses, and for the same
    ;; reason: a clause list cannot be walked by `syntax-rules'. `syntax'
    ;; itself is what `#'` reads as, and leaving it out is the "unexpected
    ;; syntax in form ()" the compiler says when it is missing.
    (only (guile) datum->syntax identifier? quasisyntax syntax syntax->datum
          syntax-case unsyntax unsyntax-splicing with-syntax
          ;; `define-custom` records the module a variable was declared
          ;; in, so that `custom-local-setter` can find the accessor
          ;; pair's `set!NAME` writer - Emacs's obarray reaches a
          ;; buffer-local binding by name, and this is the nearest
          ;; reflective equivalent.
          current-module module-ref
          ;; `custom-load-symbol` is Emacs's `require`/`load` of the
          ;; libraries named in a symbol's `custom-loads`; in this tree
          ;; a library is a module and is reached with `resolve-module`.
          ;; The hash table is the registry those names resolve through.
          resolve-module make-hash-table hash-ref hash-set!)
    ;; `get' and `put' are `fns.c`'s symbol properties, in their own
    ;; leaf so that this library can sit below `character' and `fns' -
    ;; see that library's header.
    (only (schemacs symbol-props) get put)
    ;; A `:type 'hook' option is registered by name so code that receives a
    ;; hook's *name* at run time can reach it - the obarray slice GNU
    ;; Emacs gets for free. See that library's header.
    (only (schemacs hook-table) register-hook!))

  (export
   define-custom
   custom-declare-variable
   custom-initialize-default custom-initialize-set custom-initialize-reset
   custom-initialize-changed custom-initialize-delay
   custom-reevaluate-setting *custom-delayed-init-variables*
   custom-set-default custom-set-minor-mode
   custom-local-setter %custom-variable-name
   *custom-local-buffer* *custom-set-local-function*
   set-set-default-function!
   custom-add-to-group custom-add-option custom-add-frequent-value
   custom-add-version custom-add-package-version custom-add-load
   custom-autoload custom-load-symbol register-custom-load!
   custom-add-link custom-add-dependencies custom-add-choice
   custom-handle-keyword custom-handle-all-keywords
   defgroup custom-declare-group custom-group-of-mode
   custom-variable-p custom-variable-names custom-group-names
   custom--standard-value custom--standard-value-p
   custom-variable-theme-value
   custom--getter custom--setter custom--bound?
   custom-fix-face-spec
   ;; `custom-set-variables' is the theme module's - it records into the
   ;; `user' theme, which is the theme machinery's; the defcustom half
   ;; stays here.
   *custom-current-group-alist* custom-current-group
   *custom-declare-variable-hook* *custom-dont-initialize*)
  (begin

    ;;--------------------------------------------------------------
    ;; The groups
    ;;--------------------------------------------------------------

    (define custom-group-names '())
    ;; ^ The customization groups declared so far, newest first. **A
    ;; stand-in for the obarray**, as `custom-variable-names` is: Emacs
    ;; finds a group's parents with `mapatoms` over every symbol, and
    ;; this tree has no obarray, so the groups are kept as a list.

    (define *custom-current-group-alist* (make-parameter '()))
    ;; ^ GNU Emacs's `custom-current-group-alist': "Alist of (FILE . GROUP)
    ;; controlling which group to add new options to by default. FILE
    ;; should be the value of `load-file-name' at the time the group is set
    ;; up." `load-file-name' is what `custom-current-group' consults, and
    ;; this tree has no such variable - a library knows its own file name,
    ;; but nothing publishes it as a dynamic variable the way `load' does -
    ;; so the alist is kept and is empty, and an option lands in the group
    ;; its declaration names. Named rather than faked.

    (define (custom-current-group)
      ;; GNU Emacs's `custom-current-group': the group a new option is
      ;; added to when the declaration does not say.
      ;;--------------------------------------------------------------
      (let ((entry (assq #f (*custom-current-group-alist*))))
        (and entry (cdr entry))))

    (define (custom-add-to-group group option widget)
      ;; GNU Emacs's `custom-add-to-group': "To existing GROUP add a new
      ;; OPTION of type WIDGET. If there already is an entry for OPTION and
      ;; WIDGET, nothing is done."
      ;;
      ;; The entry is `(OPTION WIDGET)' and the test is `member', so it is
      ;; by *value* - which is what keeps a library loaded twice from
      ;; listing its options twice.
      ;;--------------------------------------------------------------
      (let ((members (get group 'custom-group))
            (entry (list option widget)))
        ;; `(or members '())`: Emacs's `(member entry nil)' is nil, and
        ;; a Scheme `member' against #f raises - the elisp-nil trap.
        (unless (member entry (or members '()))
          (put group 'custom-group (append (or members '()) (list entry))))))

    (define (custom-add-version symbol version)
      ;; GNU Emacs's `custom-add-version': "To the custom option SYMBOL add
      ;; the version VERSION."
      ;;--------------------------------------------------------------
      (put symbol 'custom-version version))

    (define (custom-add-package-version symbol version)
      ;; GNU Emacs's `custom-add-package-version'.
      ;;--------------------------------------------------------------
      (put symbol 'custom-package-version version))

    (define (custom-add-load symbol load)
      ;; GNU Emacs's `custom-add-load': "To the custom option SYMBOL add
      ;; the dependency LOAD. LOAD should be either a library file name, or
      ;; a feature name."
      ;;--------------------------------------------------------------
      (let ((loads (get symbol 'custom-loads)))
        (unless (member load (or loads '()))
          (put symbol 'custom-loads (cons load (or loads '()))))))

    ;;----------------------------------------------------------------
    ;; Loading the libraries that define options
    ;; (`custom.el:681'-`:752')
    ;;----------------------------------------------------------------

    (define *custom-load-recursion* (make-parameter #f))
    ;; ^ GNU Emacs's `custom-load-recursion': "Hack to avoid recursive
    ;; dependencies." Emacs `let`-binds it around the loads, so it is a
    ;; parameter here.

    (define custom-load-registry (make-hash-table))
    ;; ^ **This tree's stand-in for `require`/`load-history`.** Emacs's
    ;; LOAD names in a symbol's `custom-loads` are library file names or
    ;; feature names, and `custom-load-symbol` either `require`s the
    ;; feature or `load`s the file. A library here has no file and no
    ;; feature; it is a module. This table maps a LOAD name (a string,
    ;; or a symbol, stringified) to that module name, and a name that is
    ;; not registered falls back to the `(schemacs NAME)` convention -
    ;; which is what makes Emacs's own names work for the tree's
    ;; libraries (`cus-edit` is `(schemacs cus-edit)`).

    (define (register-custom-load! name module)
      ;; Register LOAD NAME (a symbol or a string) as MODULE. Emacs's
      ;; libraries register themselves through the `custom-autoload`
      ;; calls its autoload cookies generate; a Scheme library has no
      ;; cookie, so a package that wants `custom-autoload` to be able to
      ;; load it calls this once, beside the autoload.
      ;;--------------------------------------------------------------
      (hash-set! custom-load-registry
                 (if (symbol? name) (symbol->string name) name)
                 module))

    (define (custom-autoload symbol load . rest)
      ;; GNU Emacs's `custom-autoload' (`custom.el:681`): "Mark SYMBOL
      ;; as autoloaded custom variable and add dependency LOAD. If NOSET
      ;; is non-nil, don't bother autoloading LOAD when setting the
      ;; variable."
      ;;--------------------------------------------------------------
      (let ((noset (and (pair? rest) (car rest))))
        (put symbol 'custom-autoload (if noset 'noset #t))
        (custom-add-load symbol load)))

    (define (custom-load-symbol symbol)
      ;; GNU Emacs's `custom-load-symbol' (`custom.el:720`): "Load all
      ;; dependencies for SYMBOL."
      ;;
      ;; Emacs first requires `cus-load` and `cus-start`, the two
      ;; generated files that map every option to its library. There is
      ;; no such pair here: a `define-custom` declaration runs when its
      ;; own library is evaluated, and the imports have usually done
      ;; that already. What remains is the walk of the symbol's own
      ;; `custom-loads`, with Emacs's recursion guard and its
      ;; `ignore-errors` around each load.
      ;;--------------------------------------------------------------
      (unless (*custom-load-recursion*)
        (parameterize ((*custom-load-recursion* #t))
          (for-each
           (lambda (load)
             (let* ((name (if (symbol? load) (symbol->string load) load))
                    (module (hash-ref custom-load-registry name)))
               ;; A registered module first; then Emacs's LOAD name read
               ;; as the tree's `(schemacs NAME)`. Unloaded and
               ;; unloadable is Emacs's `ignore-errors` arm.
               (guard (e (#t #f))
                 (if module
                     (resolve-module module)
                     (resolve-module
                      (list 'schemacs (string->symbol name)))))))
           (or (get symbol 'custom-loads) '()))))
      #f)

    (define (custom-add-option symbol option)
      ;; GNU Emacs's `custom-add-option': "To the variable SYMBOL add
      ;; OPTION."
      ;;--------------------------------------------------------------
      (let ((options (get symbol 'custom-options)))
        (unless (member option (or options '()))
          (put symbol 'custom-options (cons option (or options '()))))))

    (define custom-add-frequent-value custom-add-option)
    ;; ^ GNU Emacs's `(defalias 'custom-add-frequent-value
    ;; #'custom-add-option)'. The older name, kept because the Emacs
    ;; sources still call it.

    (define (custom-add-link symbol widget)
      ;; GNU Emacs's `custom-add-link': "To the custom option SYMBOL add
      ;; the link WIDGET."
      ;;--------------------------------------------------------------
      (let ((links (get symbol 'custom-links)))
        (unless (member widget (or links '()))
          (put symbol 'custom-links (cons widget (or links '()))))))

    (define (custom-add-dependencies symbol value)
      ;; GNU Emacs's `custom-add-dependencies': "To the custom option
      ;; SYMBOL, add dependencies specified by VALUE."
      ;;
      ;; The C's two errors are kept word for word: a VALUE that is not a
      ;; list, and a member of it that is not a symbol. "Invalid custom
      ;; dependency `%s'" is `~a' here, as every message in this tree is.
      ;;--------------------------------------------------------------
      (unless (list? value)
        (error "Invalid custom dependency `~a'" value))
      (let ((new-deps (or (get symbol 'custom-dependencies) '())))
        (for-each
         (lambda (dep)
           (unless (symbol? dep)
             (error "Invalid custom dependency `~a'" dep))
           (unless (memq dep new-deps)
             (set! new-deps (cons dep new-deps))))
         value)
        (put symbol 'custom-dependencies new-deps)))

    (define (%custom-choice-key choice)
      ;; Emacs's `(caddr (member :tag elem))' - the *value* after a
      ;; `:tag' keyword, not the tag's text. A choice with no `:tag' has
      ;; nil for it, which is why two untagged choices compare equal.
      ;;--------------------------------------------------------------
      (let ((m (memq ':tag choice)))
        (and m
             (pair? (cdr m))
             (pair? (cdr (cdr m)))
             (car (cdr (cdr m))))))

    (define (custom-add-choice variable choice)
      ;; GNU Emacs's `custom-add-choice' (`custom.el:1807`): "Add CHOICE
      ;; to the custom type of VARIABLE. If a choice with the same tag
      ;; already exists, no action is taken."
      ;;
      ;; Placed with the other `custom-add-*` functions rather than at
      ;; its C line, which is in the file's theme half; there is no
      ;; theme machinery in this library to put it beside.
      ;;--------------------------------------------------------------
      (let ((choices (get variable 'custom-type)))
        (unless (and (pair? choices) (eq? (car choices) 'choice))
          (error "Not a choice type: ~a" choices))
        (let ((key (%custom-choice-key choice)))
          (let loop ((rest (cdr choices)))
            (cond ((null? rest)
                   (put variable 'custom-type (append choices (list choice))))
                  ((equal? (%custom-choice-key (car rest)) key) #f)
                  (else (loop (cdr rest))))))))

    ;;--------------------------------------------------------------
    ;; The `defgroup' macro (`custom.el:501'-`:577')
    ;;--------------------------------------------------------------

    (define (custom-declare-group symbol members doc . clauses)
      ;; GNU Emacs's `custom-declare-group' (`custom.el:506'): "Like
      ;; `defgroup', but SYMBOL is evaluated as a normal argument."
      ;;
      ;; **CLAUSES is a list of `(KEYWORD VALUE)' lists**, not Elisp's
      ;; flat `&rest args', for the reason `custom-declare-variable`'s
      ;; docstring gives: a macro cannot alternate a datum and an
      ;; expression into one flat list without making the datum raw
      ;; syntax.
      ;;--------------------------------------------------------------
      (for-each (lambda (member)
                  (apply custom-add-to-group symbol member))
                members)
      (when doc
        ;; This text doesn't get into DOC.
        (put symbol 'group-documentation doc))
      (for-each
       (lambda (clause)
         (let ((keyword (car clause))
               (value (cadr clause)))
           (unless (symbol? keyword)
             (error "Junk in args ~a" clause))
           (cond
            ((eq? keyword ':prefix)
             ;; "The keyword :prefix can only be used for customization
             ;; groups" (`custom.el:548').
             (put symbol 'custom-prefix value))
            (else
             (custom-handle-keyword symbol keyword value 'custom-group)))))
       clauses)
      ;; Record the group on the `current' list. Emacs keys the entry by
      ;; `load-file-name'; this tree has no per-file load variable, so the
      ;; key is #f - the same entry `custom-current-group` reads, which
      ;; makes a group declared here the current group for declarations
      ;; that follow it, as Emacs's does within one file.
      (let ((elt (assq #f (*custom-current-group-alist*))))
        (if elt
            (set-cdr! elt symbol)
            (*custom-current-group-alist*
             (cons (cons #f symbol) (*custom-current-group-alist*)))))
      (unless (memq symbol custom-group-names)
        (set! custom-group-names (cons symbol custom-group-names)))
      ;; "Run `custom-declare-variable-hook'" (Emacs's `custom-define-hook').
      (for-each (lambda (hook) (hook)) (*custom-declare-variable-hook*))
      symbol)

    (define (%custom-syntax->list stx)
      ;; A syntax object that is a proper list, as a list of syntax
      ;; objects. Guile has `syntax->list` but does not export it from
      ;; `(guile)'; `easy-mmode.scm` writes the same helper out for the
      ;; same reason.
      ;;--------------------------------------------------------------
      (let loop ((s stx) (out '()))
        (syntax-case s ()
          (() (reverse out))
          ((a . d) (loop (syntax d) (cons (syntax a) out)))
          (_ (reverse out)))))

    (define-syntax defgroup
      ;; GNU Emacs's `defgroup' (`custom.el:536'): "Declare SYMBOL as a
      ;; customization group containing MEMBERS."
      ;;
      ;;   (defgroup electricity ()
      ;;     "Electric behavior for self inserting keys."
      ;;     :group 'editing)
      ;;
      ;; The keyword is *syntax* and its value an expression, as in
      ;; `define-custom'; each clause becomes `(list 'KEYWORD VALUE)`,
      ;; which is the list `custom-declare-group' walks.
      ;;--------------------------------------------------------------
      (lambda (stx)
        (define (keyword? x)
          (and (identifier? x)
               (memq (syntax->datum x)
                     '(:group :prefix :version :package-version :link
                       :load :tag))))
        (syntax-case stx ()
          ((_ name members doc clause ...)
           (let loop ((rest (%custom-syntax->list #'(clause ...)))
                      (built '()))
             (cond
              ((null? rest)
               (let ((clauses (reverse built))
                     (name-sym (datum->syntax stx
                                              (list 'quote
                                                    (syntax->datum #'name))))
                     (members-q (datum->syntax stx
                                               (list 'quote
                                                     (syntax->datum #'members)))))
                 (with-syntax ((name-sym name-sym)
                               (members-q members-q)
                               ((clause-forms ...) clauses))
                   #'(custom-declare-group name-sym members-q doc
                                           clause-forms ...))))
              ((or (null? (cdr rest)) (not (keyword? (car rest))))
               (error "Keyword ~a is missing an argument or junk in args"
                      (syntax->datum (car rest))))
              (else
               (let ((k (car rest))
                     (v (cadr rest)))
                 (loop (cddr rest)
                       (cons (with-syntax ((k k) (v v))
                               #'(list 'k v))
                             built))))))))))

    (define (custom-group-of-mode mode)
      ;; GNU Emacs's `custom-group-of-mode' (`custom.el:577'): "Return the
      ;; custom group corresponding to the major or minor MODE."
      ;;
      ;; Emacs asks `(string-match "-mode\\'" ...)'; this library sits
      ;; below `search` (and below `subr`, which would have
      ;; `string-suffix-p'), so the suffix test is spelled out - the same
      ;; test, without a regexp.
      ;;--------------------------------------------------------------
      (or (get mode 'custom-mode-group)
          (if (get mode 'custom-group)
              mode
              ;; "(and (string-match "-mode\\='" (symbol-name mode))
              ;;       (get (setq mode (intern ...)) 'custom-group))" -
              ;; the answer is the *stripped* symbol when it names a group.
              (let* ((name (symbol->string mode))
                     (n (string-length name)))
                (if (and (> n 5)
                         (string=? "-mode" (substring name (- n 5) n)))
                    (let ((base (string->symbol (substring name 0 (- n 5)))))
                      (if (get base 'custom-group) base #f))
                    #f)))))

    (define (custom-handle-keyword symbol keyword value type)
      ;; GNU Emacs's `custom-handle-keyword': "For customization option
      ;; SYMBOL, handle KEYWORD with VALUE. Fourth argument TYPE is the
      ;; custom option type."
      ;;
      ;; The last arm is the C's own `(error "Unknown keyword %s")`, which
      ;; is what makes a typo in a declaration say so at load time rather
      ;; than quietly doing nothing.
      ;;--------------------------------------------------------------
      (cond
       ((eq? keyword ':group) (custom-add-to-group value symbol type))
       ((eq? keyword ':version) (custom-add-version symbol value))
       ((eq? keyword ':package-version) (custom-add-package-version symbol value))
       ((eq? keyword ':link) (custom-add-link symbol value))
       ((eq? keyword ':load) (custom-add-load symbol value))
       ((eq? keyword ':tag) (put symbol 'custom-tag value))
       ((eq? keyword ':set-after) (custom-add-dependencies symbol value))
       (else (error "Unknown keyword ~a" keyword))))

    (define (custom-handle-all-keywords symbol args type)
      ;; GNU Emacs's `custom-handle-all-keywords' (`custom.el:590'):
      ;; "For customization option SYMBOL, handle keyword arguments
      ;; ARGS. Third argument TYPE is the custom option type."
      ;;
      ;; This is what a declaration with keywords calls last:
      ;; `custom-declare-variable' for a `defcustom' and
      ;; `custom-declare-face' (`cus-face.el:42') for a `defface'. Its
      ;; first clause is Emacs's implicit group - a declaration that
      ;; names no `:group' joins the group being declared, when there is
      ;; one.
      ;;
      ;; Emacs binds `(value (car args))' before testing that ARGS is
      ;; non-empty, which is safe there because `(car nil)' is nil; here
      ;; the test comes first, since `(car '())' raises. The printed
      ;; error is the C's either way.
      ;;--------------------------------------------------------------
      (unless (memq ':group args)
        (let ((cg (custom-current-group)))
          (when cg (custom-add-to-group cg symbol type))))
      (let loop ((rest args))
        (unless (null? rest)
          (let ((arg (car rest))
                (rest (cdr rest)))
            (unless (symbol? arg)
              (error "Junk in args ~a" rest))
            (unless (pair? rest)
              (error "Keyword ~a is missing an argument" arg))
            (custom-handle-keyword symbol arg (car rest) type)
            (loop (cdr rest))))))

    ;;--------------------------------------------------------------
    ;; The variable a symbol names
    ;;--------------------------------------------------------------
    ;;
    ;; **This is where departure 1 lives**, so it is one place and it says
    ;; so. Emacs can evaluate a symbol (`symbol-value') and assign to one
    ;; (`set'); a Scheme binding cannot be reached by name at all. So
    ;; `define-custom' passes the binding's own procedures down and
    ;; everything above goes through them.
    ;;
    ;; They are kept as symbol properties - `custom-reader' and
    ;; `custom-writer' - rather than threaded through every call, for the
    ;; reason Emacs keeps `:get' and `:set' there: a later `setopt' needs
    ;; to find them knowing only the symbol.

    (define (custom--keyword? x)
      ;; Whether X is one of a declaration's keywords - Elisp's
      ;; `(keywordp x)', which for this tree is "a symbol whose name begins
      ;; with `:'". `custom-declare-variable' asks it of the docstring too,
      ;; which is the C's `(if (keywordp doc) (error "Doc string is
      ;; missing"))'.
      ;;--------------------------------------------------------------
      (and (symbol? x)
           (let ((name (symbol->string x)))
             (and (> (string-length name) 1)
                  (char=? (string-ref name 0) #\:)))))

    (define (custom--getter symbol)
      (or (get symbol 'custom-reader)
          (error "Not a customizable variable: ~a" symbol)))

    (define (custom--setter symbol)
      (or (get symbol 'custom-writer)
          (error "Not a customizable variable: ~a" symbol)))

    (define (custom--bound? symbol)
      ;; Whether the variable has a value. A parameter always does - it is
      ;; made with one - which is departure 4 of the header, and the
      ;; reason this is a procedure rather than the `void-variable'
      ;; condition the C's `custom-initialize-default' catches.
      ;;--------------------------------------------------------------
      (procedure? (get symbol 'custom-reader)))

    (define (custom--standard-value variable)
      ;; GNU Emacs's `custom--standard-value': "Return the standard value
      ;; of VARIABLE" - `(eval (car (get variable 'standard-value)) t)'
      ;; there, a call of the thunk here.
      ;;--------------------------------------------------------------
      (let ((sv (get variable 'standard-value)))
        (and sv ((car sv)))))

    (define (custom--standard-value-p variable value)
      ;; GNU Emacs's `custom--standard-value-p' (`custom.el:703'): "Return
      ;; non-nil if VALUE is `equal' to the standard value of VARIABLE."
      ;;--------------------------------------------------------------
      (let ((sv (get variable 'standard-value)))
        (and sv (equal? value ((car sv))))))

    (define (custom-variable-theme-value variable)
      ;; GNU Emacs's `custom-variable-theme-value' (`custom.el:1736'):
      ;; "Return (list VALUE) indicating the custom theme value of
      ;; VARIABLE. ... This function returns nil if no custom theme
      ;; specifies a value for VARIABLE."
      ;;--------------------------------------------------------------
      (let ((theme-value (get variable 'theme-value)))
        (and theme-value (cdr (car theme-value)))))

    (define (custom-variable-p variable)
      ;; GNU Emacs's `custom-variable-p`: "A customizable variable is
      ;; either (i) a variable whose property list contains a non-nil
      ;; `standard-value' or `custom-autoload' property, or (ii) an alias
      ;; for another customizable variable."
      ;;
      ;; The alias arm is `(indirect-variable variable)'; this tree has no
      ;; variable aliases (`defvaralias' is not ported), so it is not
      ;; carried.
      ;;--------------------------------------------------------------
      (and (symbol? variable)
           (or (get variable 'standard-value)
               (get variable 'custom-autoload))
           #t))

    ;;--------------------------------------------------------------
    ;; Initializing the variable
    ;;--------------------------------------------------------------
    ;;
    ;; Emacs has five of these and a declaration picks one with
    ;; `:initialize'; the default is `custom-initialize-reset'. Four are
    ;; here, the delay one included - see its comment for why a tree with
    ;; no dump still needs it. The one that is not,
    ;; `custom-initialize-after-file-load', exists for
    ;; `after-load-functions', which this tree has not.
    ;;
    ;; **The saved value is what makes them differ.** Each one asks, in its
    ;; own order, for (a) the value the variable has now, (b) the value the
    ;; user saved for it (`saved-value'), or (c) the standard. Nothing in
    ;; this tree writes `saved-value' yet - there is no `setopt' and no
    ;; Customize buffer - so (b) is always absent and the four agree; they
    ;; are written out in their own shapes anyway, because the day one of
    ;; them is reachable is the day the difference matters.

    (define (custom-initialize-default symbol standard)
      ;; GNU Emacs's `custom-initialize-default': "Initialize SYMBOL based
      ;; on EXP. Set the symbol to EXP if the variable has not been set
      ;; already."
      ;;
      ;; The C asks `(default-toplevel-value symbol)' inside a
      ;; `condition-case' for `void-variable' - "is it bound at all" - and
      ;; sets only when it is not. A parameter is always bound, so this
      ;; leaves the value it was made with, which is STANDARD: the same
      ;; answer, arrived at one step earlier.
      ;;--------------------------------------------------------------
      (unless (custom--bound? symbol)
        ((custom--setter symbol) symbol (standard))))

    (define (custom-initialize-set symbol standard)
      ;; GNU Emacs's `custom-initialize-set`: "If the symbol doesn't have a
      ;; default binding already, then set it using its `:set' function (or
      ;; `set-default-toplevel-value' if it has none)."
      ;;--------------------------------------------------------------
      (unless (custom--bound? symbol)
        ((or (get symbol 'custom-set) (custom--setter symbol))
         symbol
         (standard))))

    (define (custom-initialize-reset symbol standard)
      ;; GNU Emacs's `custom-initialize-reset`: "The value is either the
      ;; symbol's current value (as obtained using the `:get' function), if
      ;; any, or the value in the symbol's `saved-value' property if any,
      ;; or (last of all) the value of EXP."
      ;;
      ;; This is the default initializer, and it is the one that runs for
      ;; an ordinary `define-custom'.
      ;;--------------------------------------------------------------
      ((or (get symbol 'custom-set) (custom--setter symbol))
       symbol
       (if (custom--bound? symbol)
           ((or (get symbol 'custom-get) (custom--getter symbol)) symbol)
           (standard))))

    (define (custom-initialize-changed symbol standard)
      ;; GNU Emacs's `custom-initialize-changed`: "Like
      ;; `custom-initialize-reset', but only use the `:set' function if not
      ;; using the standard setting. For the standard setting, use
      ;; `set-default-toplevel-value'."
      ;;--------------------------------------------------------------
      (if (custom--bound? symbol)
          ((custom--setter symbol)
           symbol
           ((or (get symbol 'custom-get) (custom--getter symbol)) symbol))
          ((or (get symbol 'custom-set) (custom--setter symbol))
           symbol
           (standard))))

    (define *custom-delayed-init-variables* (make-parameter '()))
    ;; ^ GNU Emacs's `custom-delayed-init-variables' (`custom.el:123'):
    ;; "List of variables whose initialization is pending until startup.
    ;; Once this list has been processed, this var is set to a non-list
    ;; value." A parameter here, as this file's other process-global
    ;; registries are: `custom.scm` and `startup.scm` are two libraries,
    ;; and a parameter is the one spelling both can read and write.

    (define (custom-initialize-delay symbol standard)
      ;; GNU Emacs's `custom-initialize-delay' (`custom.el:127'): "Delay
      ;; initialization of SYMBOL to the next Emacs start. This is used in
      ;; files that are preloaded (or for autoloaded variables), so that
      ;; the initialization is done in the run-time context rather than
      ;; the build-time context. This also has the side-effect that the
      ;; (delayed) initialization is performed with the :set function."
      ;;
      ;; Emacs's `internal--define-uninitialized-variable' call is not
      ;; carried: it exists to keep `boundp' false until the delay is
      ;; over, and a `define-custom' variable is its parameter from the
      ;; moment it is made.
      ;;
      ;; **This tree has the same ordering problem a dumped Emacs has**,
      ;; which is why the initializer is needed even though nothing is
      ;; preloaded: a declaration that runs before the commands its `:set'
      ;; calls exists would run the fallback instead. `transient-mark-mode'
      ;; is the case - `cus-start.el' declares it with this initializer and
      ;; `:set custom-set-minor-mode', which runs the mode's *command*, and
      ;; the command is `simple.el''s, defined long after `buffer.c''s
      ;; variable. The list is processed at `command-line'
      ;; (`startup.el:1479'), before the init file is read, by
      ;; `startup.scm'.
      ;;--------------------------------------------------------------
      (if (list? (*custom-delayed-init-variables*))
          (unless (memq symbol (*custom-delayed-init-variables*))
            (*custom-delayed-init-variables*
             (cons symbol (*custom-delayed-init-variables*))))
          ;; "In case this is called after startup, there is no 'later' to
          ;; which to delay it, so initialize it 'normally' (bug#47072)."
          (custom-initialize-reset symbol standard)))

    (define (custom-reevaluate-setting symbol)
      ;; GNU Emacs's `custom-reevaluate-setting' (`custom.el:851'):
      ;; "Reset the value of SYMBOL by re-evaluating its saved or standard
      ;; value. Use the :set function to do so. This is useful for
      ;; customizable options that are defined before their standard value
      ;; can really be computed. E.g. dumped variables whose default
      ;; depends on run-time information."
      ;;
      ;; "For `custom-initialize-delay', however, it is documented that
      ;; 'the (delayed) initialization is performed with the :set
      ;; function'." - so the `:set' is always called, even though the
      ;; variable is already bound; that is what makes
      ;; `custom-set-minor-mode' run the mode at startup.
      ;;
      ;; A placement departure: Emacs has this further down the file,
      ;; beside the theme machinery, which is `theme.scm' here - so it
      ;; sits with the initializers it is called beside. The `saved-value'
      ;; arm is written for a Customize buffer, which is not ported: no
      ;; `saved-value' is ever written here, so the standard is the answer.
      ;;--------------------------------------------------------------
      ((or (get symbol 'custom-set) (custom--setter symbol))
       symbol
       (let ((saved (get symbol 'saved-value)))
         (if saved ((car saved)) (custom--standard-value symbol)))))

    (define *set-default-function* #f)
    ;; ^ The seam `custom-set-default`'s plain-variable arm writes
    ;; through: `data.c`'s `set-default`, installed by `data.scm`.
    ;; A plain variable (a capability installed once), not a parameter -
    ;; nothing `let`-binds it, and it must be the same value in every
    ;; thread.

    (define (set-set-default-function! function)
      ;; Install the writer above. Called by `data.scm` as it loads.
      ;;--------------------------------------------------------------
      (set! *set-default-function* function))

    (define *custom-local-buffer* (make-parameter #f))
    ;; ^ GNU Emacs's `custom-local-buffer' (`custom.el:751`): "Non-nil,
    ;; in a Customization buffer, means customize a specific buffer. If
    ;; this variable is non-nil, it should be a buffer, and it means
    ;; customize the local bindings of that buffer." A parameter, as the
    ;; convention makes every dynamically bound variable; Emacs also
    ;; makes it a *permanent local* of the Custom buffer, which has no
    ;; counterpart for a global parameter.

    (define *custom-set-local-function* (make-parameter #f))
    ;; This tree's seam for the local arm below: it belongs to a
    ;; buffer-aware library (`with-current-buffer` is `buffer.scm`'s, and
    ;; this library sits below it), so `cus-edit.scm` installs a
    ;; procedure `(VARIABLE VALUE)` that writes the target buffer's local
    ;; binding through `custom-local-setter`.

    (define (custom-set-default variable value)
      ;; GNU Emacs's `custom-set-default' (`custom.el:759`): "Default
      ;; :set function for a customizable variable. Normally, this sets
      ;; the default value of VARIABLE to VALUE, but if
      ;; `custom-local-buffer' is non-nil, this sets the local binding in
      ;; that buffer instead."
      ;;
      ;; **The local arm is carried through a seam and a reflective
      ;; lookup.** Emacs `set`s the variable in that buffer; this tree's
      ;; options are parameters, so the writer is the accessor pair's
      ;; `set!NAME` - found by `custom-local-setter` in the module that
      ;; declared the option. An option with no such writer (a plain
      ;; parameter) has no per-buffer storage here; it signals rather
      ;; than silently changing the global, which is the named
      ;; variable-system departure.
      ;;
      ;; The default arm is the C's `set-default-toplevel-value`, spelled
      ;; with the writer `define-custom' recorded for the binding -
      ;; which calls the parameter, this tree's way of setting a default.
      ;;--------------------------------------------------------------
      (if (*custom-local-buffer*)
          (if (*custom-set-local-function*)
              ((*custom-set-local-function*) variable value)
              (error "Buffer-local customization is not supported for ~a"
                     variable))
          ;; The writer `define-custom` recorded (`custom-writer`).
          ;; `custom--setter` is not used here: it raises for a plain
          ;; variable, and this arm exists for exactly the plain variable
          ;; Emacs sets with `set-default-toplevel-value`.
          (let ((writer (get variable 'custom-writer)))
            (if writer
                (writer variable value)
                ;; **The plain-variable arm is Emacs's
                ;; `set-default-toplevel-value`.** It was missing, so
                ;; `custom-set-default` on a symbol that no `define-custom`
                ;; declared did nothing at all; Emacs sets the symbol's
                ;; default value whether or not it was ever customized.
                ;;
                ;; `set-default` arrives through a seam: it is `data.c`'s,
                ;; and `data.scm` sits above `buffer`, which sits above
                ;; `character`, which imports this library - so importing
                ;; `data` here would close a cycle (measured: "no code for
                ;; module (schemacs custom)"). `data.scm` installs the
                ;; writer as it loads.
                ;; **A plain variable, so it is read bare** - `(*x*)` is
                ;; how a *parameter* is read, and writing that here called
                ;; the installed writer with no arguments (measured: "Wrong
                ;; number of arguments to #<procedure set-default (a b)>").
                (if *set-default-function*
                    (*set-default-function* variable value)
                    #f)))))

    (define (%custom-bare-name symbol)
      ;; The Emacs spelling of a `define-custom` variable's name: this
      ;; tree's parameters carry an asterisk at each end (AGENTS.md's
      ;; convention), and the code a `:set' reaches - a minor mode's
      ;; command and the registration `define-minor-mode` files it
      ;; under - uses the bare name the Emacs source writes. `#f` when
      ;; the symbol is not starred.
      ;;--------------------------------------------------------------
      (let* ((s (symbol->string symbol))
             (n (string-length s)))
        (if (and (> n 2)
                 (char=? (string-ref s 0) #\*)
                 (char=? (string-ref s (- n 1)) #\*))
            (string->symbol (substring s 1 (- n 1)))
            #f)))

    (define (%custom-starred-name symbol)
      (let ((s (symbol->string symbol)))
        (and (> (string-length s) 0)
             (string->symbol (string-append "*" s "*")))))

    (define (%custom-declared? symbol)
      (and (symbol? symbol)
           (or (get symbol 'custom-reader)
               (get symbol 'standard-value)
               (get symbol 'custom-type))))

    (define (%custom-variable-name symbol)
      ;; Answer the spelling of SYMBOL that carries this tree's
      ;; `define-custom` properties, when the caller used the other one.
      ;; A user option declared as `*tab-width*` is reachable from the
      ;; bare `tab-width` that init files and the Emacs sources write;
      ;; `debug-on-error` is declared bare and reachable from its
      ;; starred spelling. Emacs needs no such hop - its obarray has one
      ;; name - so this is the two-spelling rule `custom-set-minor-mode`
      ;; already carries, exported for `setopt` and the toggles.
      ;;--------------------------------------------------------------
      (if (or (not (symbol? symbol)) (%custom-declared? symbol))
          symbol
          (let* ((bare (%custom-bare-name symbol))
                 (starred (and (not bare) (%custom-starred-name symbol))))
            (cond ((and bare (%custom-declared? bare)) bare)
                  ((and starred (%custom-declared? starred)) starred)
                  (else symbol)))))

    (define (custom-record-declaring-module! symbol module)
      ;; Record the library an option was declared in. A private half of
      ;; `define-custom`'s expansion: `custom-local-setter` looks the
      ;; accessor pair up in it, the way Emacs's obarray finds the
      ;; buffer-local binding by name.
      ;;--------------------------------------------------------------
      (put symbol 'custom-module module))

    (define (custom-local-setter symbol)
      ;; The writer for SYMBOL's *buffer-local* binding, or #f. Emacs
      ;; reaches it with `set-local` on the obarray; a Scheme binding
      ;; has no reflection by name, so an accessor-pair option's
      ;; `set!NAME` - defined beside its reader in the library that
      ;; declared it - is looked up with `module-ref`. This is what
      ;; `setopt-local` and `custom-set-default`'s local arm call.
      ;;--------------------------------------------------------------
      (let* ((sym (%custom-variable-name symbol))
             (module (and (symbol? sym) (get sym 'custom-module)))
             (base (and (symbol? sym) (or (%custom-bare-name sym) sym))))
        (and module base
             (module-ref module
                         (string->symbol
                          (string-append "set!" (symbol->string base)))
                         #f))))

    (define (custom-set-minor-mode variable value)
      ;; GNU Emacs's `custom-set-minor-mode` (`custom.el:769`): ":set
      ;; function for minor mode variables. Normally, this sets the
      ;; default value of VARIABLE to nil if VALUE is nil and to t
      ;; otherwise, but if `custom-local-buffer' is non-nil, this sets the
      ;; local binding in that buffer instead."
      ;;
      ;; **The mode's command is registered, not looked up.** Emacs
      ;; `funcall`s the mode's *symbol*, which in a Lisp-2 is also the
      ;; command; a Scheme symbol is not callable, so `define-minor-mode`
      ;; files the command it just defined under the
      ;; `custom-set-minor-mode-command` property (`easy-mmode.scm`),
      ;; keyed by the mode's symbol. That is the same hop Emacs makes
      ;; through the obarray, made explicit.
      ;;
      ;; A variable with no registration falls back to
      ;; `custom-set-default`. Emacs reaches its fallback for an
      ;; *autoloaded* mode that is not loaded yet; the tree's equivalent
      ;; is a variable that no `define-minor-mode` generated.
      ;;
      ;; **The registration is under the mode's *bare* name**, and
      ;; VARIABLE may carry this tree's stars: `define-custom *x*` records
      ;; the custom variable under the starred spelling (the convention
      ;; AGENTS.md gives), while `define-minor-mode transient-mark-mode`
      ;; files the command under the name Emacs uses. So the lookup tries
      ;; the symbol it was given and then the star-stripped spelling -
      ;; the same two-spelling rule `mode-line-symbol-value` reads a
      ;; customizable variable with, from the other side. A user's
      ;; `(customize-set-variable '*x* v)' and the declaration's own
      ;; `:set', which is handed the starred symbol, both reach the mode.
      ;;
      ;; **The `custom-local-buffer' arm is not carried**, for the reason
      ;; `custom-set-default` gives: it exists for the Customize buffer,
      ;; which is not ported.
      ;;--------------------------------------------------------------
      (let ((command (or (get variable 'custom-set-minor-mode-command)
                         (let ((bare (%custom-bare-name variable)))
                           (and bare
                                (get bare
                                     'custom-set-minor-mode-command))))))
        (if command
            (command (if (or (not value) (null? value)) 0 1))
            (custom-set-default variable value))))

    ;;--------------------------------------------------------------
    ;; The hook and the switch
    ;;--------------------------------------------------------------

    (define *custom-declare-variable-hook* (make-parameter '()))
    ;; ^ GNU Emacs's `custom-declare-variable-hook' (called
    ;; `custom-define-hook' until 2026, and still run under that name in
    ;; the C): "Hook run after every variable definition." A parameter
    ;; here, the way this tree spells a global variable.

    (define *custom-dont-initialize* (make-parameter #f))
    ;; ^ GNU Emacs's `custom-dont-initialize': "Non-nil means `defcustom'
    ;; should not initialize the variable. That is used to make the load
    ;; sequence more efficient." Emacs binds it around its own dump; it is
    ;; here because `custom-declare-variable' reads it, so a declaration
    ;; that wants the record without the assignment can bind it.

    ;;--------------------------------------------------------------
    ;; One clause
    ;;--------------------------------------------------------------

    (define (custom--apply-clause! symbol clause state)
      ;; Handle one `(KEYWORD VALUE)' of a declaration, and answer STATE
      ;; with whatever the clause changed.
      ;;
      ;; **One clause in one procedure**, rather than the C's `(while args
      ;; ... (cond ((eq keyword :initialize) ...) ...))`: the arms are the
      ;; same arms, but a Scheme `cond` nested inside a walk inside a
      ;; `let` inside a procedure is four levels of parenthesis with
      ;; nothing in the middle of them, and this is that code with the
      ;; middle lifted out where it can be read.
      ;;--------------------------------------------------------------
      (unless (and (pair? clause) (pair? (cdr clause)))
        (error "Keyword ~a is missing an argument" clause))
      (let ((keyword (car clause))
            (value (cadr clause)))
        (unless (custom--keyword? keyword)
          ;; the C's `(unless (symbolp keyword) (error "Junk in args %S"
          ;; args))', where the keywords *are* symbols
          (error "Junk in args ~a" clause))
        (cond
         ((eq? keyword ':initialize)
          (set-cdr! (assq 'initialize state) value))
         ((eq? keyword ':set) (put symbol 'custom-set value))
         ((eq? keyword ':get) (put symbol 'custom-get value))
         ((eq? keyword ':require)
          (set-cdr! (assq 'requests state)
                    (cons value (cdr (assq 'requests state)))))
         ((eq? keyword ':risky) (put symbol 'risky-local-variable value))
         ((eq? keyword ':safe) (put symbol 'safe-local-variable value))
         ((eq? keyword ':local)
          ;; "(when (memq value '(t permanent)) (setq buffer-local t))"
          ;; and the `permanent-local' property beside it.
          ;;
          ;; **Automatic buffer-locality is not carried.** Emacs's
          ;; `make-variable-buffer-local' makes a variable take a
          ;; per-buffer value in every buffer; this tree's buffer-local
          ;; variables are entries in a per-buffer table that code reads
          ;; through `buffer-local-value', and a plain variable has no
          ;; such switch. The properties are put, so a reader can see what
          ;; the declaration asked for.
          (when (memq value '(#t permanent))
            (put symbol 'buffer-local #t))
          (when (memq value '(permanent permanent-only))
            (put symbol 'permanent-local #t)))
         ((eq? keyword ':type) (put symbol 'custom-type value))
         ((eq? keyword ':options)
          (if (get symbol 'custom-options)
              (for-each (lambda (option) (custom-add-option symbol option))
                        value)
              (put symbol 'custom-options (list-copy value))))
         (else
          (custom-handle-keyword symbol keyword value 'custom-variable))))
      state)

    (define (custom--initializer state)
      ;; Which initializer the declaration asked for: the `:initialize'
      ;; clause when there is one, `custom-initialize-reset' otherwise.
      ;;--------------------------------------------------------------
      (let ((asked (assq 'initialize state)))
        (if asked (cdr asked) custom-initialize-reset)))

    (define (custom--requests state)
      ;; The `:require' clauses, as a list of symbols.
      ;;--------------------------------------------------------------
      (let ((asked (assq 'requests state)))
        (if asked (cdr asked) '())))

    ;;--------------------------------------------------------------
    ;; `custom-declare-variable'
    ;;--------------------------------------------------------------

    (define custom-variable-names '())
    ;; ^ The custom variables declared so far, newest first. **This is a
    ;; stand-in for the obarray**, which Guile does not have: Emacs's
    ;; `read-variable' (`minibuf.c:1496') completes over `Vobarray' with
    ;; `custom-variable-p' as the predicate, and there is nothing here to
    ;; complete over without a list. A process-global registry, so a plain
    ;; variable and no stars.
    (define (custom-declare-variable symbol standard doc reader writer . clauses)
      ;; GNU Emacs's `custom-declare-variable' (`custom.el:169'): "Like
      ;; `defcustom', but SYMBOL and DEFAULT are evaluated as normal
      ;; arguments. DEFAULT should be an expression to evaluate to compute
      ;; the default value, not the default value itself."
      ;;
      ;; **Two arguments more than the C's**, and they are departure 1:
      ;; READER and WRITER are the binding's own
      ;; `default-toplevel-value' and `set-default-toplevel-value'. They
      ;; are remembered on the symbol, so a caller holding only the symbol
      ;; can still reach the variable.
      ;;
      ;; CLAUSES is a list of `(KEYWORD VALUE)' lists, which is what
      ;; `define-custom' emits; the C's `&rest args' is one flat list read
      ;; two at a time, and a macro cannot alternate a datum and an
      ;; expression into one list without turning the datum into raw
      ;; syntax. Same contents, grouped.
      ;;--------------------------------------------------------------
      (unless (memq symbol custom-variable-names)
        (set! custom-variable-names (cons symbol custom-variable-names)))
      (put symbol 'standard-value (list standard))
      ;; "Maybe this option was rogue in an earlier version. It no longer
      ;; is."
      (when (get symbol 'force-value)
        (put symbol 'force-value #f))
      (when (custom--keyword? doc)
        (error "Doc string is missing"))
      (put symbol 'custom-reader reader)
      (put symbol 'custom-writer writer)
      ;; "Unless `:group' is given, add it to the current group."
      (unless (memq ':group (map car clauses))
        (let ((group (custom-current-group)))
          (when group (custom-add-to-group group symbol 'custom-variable))))
      (let ((state (list (cons 'initialize custom-initialize-reset)
                         (cons 'requests '()))))
        (for-each (lambda (clause)
                    (set! state (custom--apply-clause! symbol clause state)))
                  clauses)
        ;; "Set the docstring, record the var on load-history, as well as
        ;; set the special-variable-p flag" - the docstring is the part
        ;; this tree has a place for.
        (put symbol 'variable-documentation doc)
        (put symbol 'custom-requests (custom--requests state))
        ;; "Do the actual initialization."
        (unless (*custom-dont-initialize*)
          ((custom--initializer state) symbol standard)
          ;; The C's reset of a `saved-value' that a *theme* put there:
          ;; with no themes here it can never be set, and it is written
          ;; anyway so that the day one exists this does not have to be
          ;; remembered.
          ;;
          ;; **`(and (pair? ...) ...)' and not `(car (car ...))'**: in
          ;; Elisp `(caar nil)' is nil, so the C's test is false when the
          ;; property is absent; here `(car #f)' raises - the
          ;; elisp-nil-versus-Scheme trap this tree keeps meeting.
          (let* ((theme-value (get symbol 'theme-value))
                 (theme (and (pair? theme-value)
                             (pair? (car theme-value))
                             (car (car theme-value)))))
            (when (and theme (not (eq? theme 'user)) (get symbol 'saved-value))
              (put symbol 'saved-value #f)))))
      ;; A `:type 'hook' option is a hook, and a hook is exactly what code
      ;; that is handed a *name* at run time must resolve (Magit's Git
      ;; hooks arrive from a shell script through emacsclient as a
      ;; string). The reader/writer are Emacs's `symbol-value' and `set'
      ;; for this variable, so they are the index's getter and setter.
      (let ((type (get symbol 'custom-type)))
        (when (or (eq? type 'hook)
                  (and (pair? type) (eq? (car type) 'hook)))
          (register-hook! symbol reader writer
                          (get symbol 'custom-parameter))))
      (for-each (lambda (hook) (hook)) (*custom-declare-variable-hook*))
      symbol)

    ;;--------------------------------------------------------------
    ;; `define-custom'
    ;;--------------------------------------------------------------

    (define-syntax define-custom
      ;; Declare a customizable variable: GNU Emacs's `defcustom'
      ;; (`custom.el:269'), spelled the way this tree spells one.
      ;;
      ;;   (define-custom *scroll-step* 0
      ;;     "Number of lines to scroll when point goes off screen."
      ;;     :type 'integer
      ;;     :group 'scrolling)
      ;;
      ;; NAME is the variable, STANDARD an expression for its standard
      ;; value, DOC the documentation string, and the rest Elisp's flat
      ;; `[KEYWORD VALUE]...' with the keywords spelled the way this tree
      ;; spells them (departure 2 of the header).
      ;;
      ;; **The clause list cannot be walked by `syntax-rules'**: the
      ;; keywords have to be recognised and each one's value kept as an
      ;; *expression*, and a pattern cannot say "and now a keyword".
      ;; `define-minor-mode' walks its clauses the same way for the same
      ;; reason, so this is that walk with these keywords in it.
      ;;
      ;; **It defines a parameter** - `(define *name* (make-parameter
      ;; standard))`, read as `(*name*)`, written by calling it - because
      ;; Emacs's `defcustom' makes a *special* variable: ported Elisp
      ;; `let`-binds options (`(let ((fill-column 40)) ...)' is ordinary
      ;; code), and under this tree's convention a dynamically bound
      ;; variable is a parameter whose name carries asterisks (AGENTS.md).
      ;; A plain variable would make that `let` shadow lexically, and the
      ;; callee would go on reading the global without a word.
      ;;
      ;; `custom-declare-variable' is still handed the binding's own reader
      ;; and writer, because a procedure cannot reach a binding by name -
      ;; Emacs's `symbol-value' and `set' have no Scheme equivalent. They
      ;; take the *symbol* and ignore it, which is Emacs's calling
      ;; convention - `(funcall (or (get symbol 'custom-get)
      ;; #'default-toplevel-value) symbol)' - kept so that a `:get' or
      ;; `:set' written from Emacs's documentation has the arguments it
      ;; expects. A `:get' or `:set' clause, given, is consulted first.
      ;;--------------------------------------------------------------
      (lambda (stx)
        (define (keyword? x)
          (and (identifier? x)
               (memq (syntax->datum x)
                     '(:type :group :initialize :set :get :require :risky
                       :safe :local :options :version :package-version
                       :link :load :tag :set-after))))
        ;; The clauses as `(KEYWORD-SYNTAX . VALUE-SYNTAX)' pairs.
        ;;
        ;; **The keyword is kept as *syntax* and not as a datum**:
        ;; unsyntaxing a bare symbol into the expansion is "raw symbol in
        ;; macro output", while an *identifier* unsyntaxed into a `quote'
        ;; form is the ordinary `(quote :type)' and emits the symbol.
        ;; (Found by doing it the other way round first.)
        ;;----------------------------------------------------------
        (define (parse clauses)
          (let loop ((rest clauses) (out '()))
            (cond
             ((null? rest) (reverse out))
             ((keyword? (car rest))
              (unless (pair? (cdr rest))
                (error "Keyword ~a is missing an argument"
                       (syntax->datum (car rest))))
              (loop (cddr rest)
                    (cons (cons (car rest) (cadr rest)) out)))
             (else
              (error "Junk in args ~a" (map syntax->datum rest))))))
        (syntax-case stx ()
          ((_ name standard docstring clause ...)
           (let ((clauses (parse #'(clause ...))))
             #`(begin
                 (define name (make-parameter standard))
                 ;; Remember the parameter object so the hook index can
                 ;; carry it (a symbol-addressed `add-hook` needs the
                 ;; object to key the buffer-local half and to write).
                 (put 'name 'custom-parameter name)
                 (custom-declare-variable
                  'name
                  (lambda () standard)
                  docstring
                  (lambda (symbol) (name))
                  (lambda (symbol value) (name value))
                  #,@(map (lambda (clause)
                            ;; `(list ':type <the value expression>)' - the
                            ;; keyword as data and the value as code, which
                            ;; is the clause list `custom-declare-variable'
                            ;; walks.
                            #`(list (quote #,(car clause)) #,(cdr clause)))
                          clauses))
                 (custom-record-declaring-module! 'name (current-module))))))))


    (define (custom-fix-face-spec spec)
      "Convert face SPEC, replacing obsolete :bold and :italic attributes.
Also change :reverse-video to :inverse-video."
      ;; GNU Emacs's `custom-fix-face-spec' (`custom.el:1012').
      ;;--------------------------------------------------------------
      (when (or (null? spec) (pair? spec))
        (if (or (memq ':bold spec)
                (memq ':italic spec)
                (memq ':reverse-video spec))
            (let ((result '()))
              (let loop ((spec spec))
                (when (pair? spec)
                  (let ((key (car spec))
                        (val (and (pair? (cdr spec)) (cadr spec))))
                    (cond ((eq? key ':italic)
                           (set! result (cons 'italic result))
                           (set! result (cons ':slant result)))
                          ((eq? key ':bold)
                           (set! result (cons 'bold result))
                           (set! result (cons ':weight result)))
                          ((eq? key ':reverse-video)
                           (set! result (cons val result))
                           (set! result (cons ':inverse-video result)))
                          (else
                           (set! result (cons val result))
                           (set! result (cons key result))))
                    (loop (cddr spec)))))
              (reverse result))
            spec)))

    )
)
