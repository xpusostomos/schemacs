;; Tests for `(schemacs transient)' tranche 2: the Define section of
;; GNU Emacs's `lisp/transient.el' (the built-in copy,
;; v0.13.9-11-gc851a68-builtin) - the definition macros, the spec
;; parser, layout storage and the Edit commands.
;;
;; Every expectation measured on Emacs 31.1 with `(require 'transient)'
;; is marked "Emacs:" with the value it answered; the remaining rows
;; are this tree's representation of the same fact (a nil plist is the
;; empty list here, an inline suffix command is a procedure where Emacs
;; interns a `transient:...' symbol - both named in DEPARTURES.md).
;;
;; **Specifications are vectors (`#(...)')**, not `[...]': Guile's
;; reader treats brackets as parentheses (the tree's standing note).
;; Keywords inside a specification are *data* and are written bare
;; (`:class', `:info'); keywords in an evaluated list are quoted
;; (`':key').
;;
;; Not testable until later tranches: `transient-define-infix' and its
;; `transient-define-argument' alias evaluate a `define-alias' to
;; `transient--default-infix-command', which arrives with the runtime;
;; a `{p}' key needs `transient-common-command-prefix', which arrives
;; with the Variables/Commands sections.
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs transient)
       transient--expand-define-args
       transient--parse-child transient--parse-group transient--parse-suffix
       transient--derive-shortarg transient--suffix-predicate
       transient--nth transient--set-layout transient--get-layout
       transient--get-children transient-parse-suffix transient-parse-suffixes
       transient-insert-suffix transient-append-suffix
       transient-replace-suffix transient-inline-group
       transient-remove-suffix transient-suffix-put transient-get-suffix
       transient--suffix-props transient--locate-child transient--match-child
       transient--suffix-key transient--command-key
       transient--suffix-prototype transient-set-default-level
       transient-define-prefix transient-define-group
       transient-define-suffix transient-augment-suffix
       transient-define-infix transient-define-argument
       transient-error-on-insert-failure)
 (only (schemacs command) define-command command-record-named command-api)
 (only (schemacs symbol-props) get put)
 (only (schemacs fns) plist-get)
 (only (schemacs core eieio) oref)
 (only (schemacs subr) error-message-string string-suffix-p string-prefix-p))

(test-begin "schemacs_transient_define")

;; -------------------------------------------------------------------------------------------------
;; The expander - Emacs's own answers

(test-equal "expand: a docstring, a slot, groups, an interactive form and a body"
            (list #f '(:scope (quote a))
                  (list (vector (list 'transient-column) "x"))
                  "Doc" '((interactive) (+ 1 2)) #t)
            (transient--expand-define-args
             (list "Doc" ':scope (list 'quote 'a)
                   (vector (list 'transient-column) "x")
                   (list 'interactive) '(+ 1 2))
             '() 'f #f))
(test-equal "expand: a declare's interactive-only is read and the declare dropped"
            (list #f '() '() #f '((interactive) 1) #f)
            (transient--expand-define-args
             (list (list 'declare (list 'interactive-only #f))
                   (list 'interactive) 1)
             '() 'f #f))
(test-equal "expand: a quoted class is unquoted"
            (list 'transient-option '() '() #f '((interactive)) #t)
            (transient--expand-define-args
             (list ':class (list 'quote 'transient-option) (list 'interactive))
             '() 'f #f))
(test-equal "expand: a body without an interactive form signals"
            "f: Interactive form missing"
            (guard (e (#t (error-message-string e)))
              (transient--expand-define-args (list "Doc" 1) '() 'f #f)
              #f))
(test-equal "expand: a body where none is allowed signals"
            "transient-define-prefix: No function body allowed"
            (guard (e (#t (error-message-string e)))
              (transient--expand-define-args
               (list (list 'interactive)) '() 'transient-define-prefix #t)
              #f))
(test-equal "expand: a non-list arglist signals"
            "Mandatory ARGLIST is missing"
            (guard (e (#t (error-message-string e)))
              (transient--expand-define-args '() 'foo 'f #f)
              #f))

;; -------------------------------------------------------------------------------------------------
;; The small helpers - Emacs: ("-v" "-v" nil nil nil)

(test-equal "derive-shortarg: the accepted and rejected forms"
            (list "-v" "-v" #f #f #f)
            (map transient--derive-shortarg
                 '("-v" "-v=" "--verbose" "-ab" "x")))
;; Emacs: ((:if foo) nil (:if foo) (:if-nil baz))
(test-equal "suffix-predicate: the first property in Emacs's list order"
            (list '(:if foo) #f '(:if foo) '(:if-nil baz))
            (map transient--suffix-predicate
                 '((transient-suffix :if foo :if-not bar)
                   (transient-suffix :key "x")
                   (transient-option :if-not bar :if foo)
                   (transient-suffix :if-nil baz))))
;; Emacs: (a c nil c a)
(test-equal "nth: positive, past the end and negative"
            (list 'a 'c #f 'c 'a)
            (map (lambda (n) (transient--nth n '(a b c))) '(0 2 5 -1 -5)))

;; -------------------------------------------------------------------------------------------------
;; The fixtures

(define-command (tdc-cmd) "A command." (interactive) 'ran)

(transient-define-suffix tdc-suffix () "A suffix." (interactive) 'suffix-ran)
(transient-define-suffix tdc-nobody ())

(transient-define-group tdc-group #("G" ("y" "Do y" tdc-cmd)))

(transient-define-prefix tdc-prefix ()
  "Docs."
  #("Group" ("x" "Do x" tdc-cmd)))

(transient-define-prefix tdc-body (n)
  "Body docs."
  (interactive "p")
  (* n 2))

(transient-define-prefix tdc-slots ()
  :scope 'sc :level 2
  #("G" ("x" "X" tdc-cmd)))

(transient-define-prefix tdc-rich ()
  #("G" (2 "x" "Do x" tdc-cmd)
        ("d" Description tdc-cmd)
        ("o" "Opt" "--opt=" :class transient-option)
        ("i" "Info" :info "hint")
        ("c" "C" "--c" :cons "arg" :key "k")
        ("a" "A" "--aa")))

(transient-define-prefix tdc-inline ()
  #("I" ("i" "Inline" (lambda () (interactive) 42))))

(transient-define-prefix tdc-groupcls ()
  #(#(:class transient-row "R" ("x" "X" tdc-cmd))))

(transient-define-prefix tdc-include () #(tdc-group))

(transient-define-prefix tdc-multi ()
  #("A" ("a" "A" tdc-cmd))
  #("B" ("b" "B" tdc-cmd)))

(transient-define-prefix tdc-edit ()
  #("G" ("x" "Do x" tdc-cmd) ("a" "A" "--aa")))

(transient-define-prefix tdc-conflict ()
  #("G" ("x" "X" tdc-cmd) ("a" "A" "--aa")))

(transient-define-group tdc-ig #("In" ("q" "Q" tdc-cmd)))
(transient-define-prefix tdc-pinline () #(tdc-ig))

(transient-define-suffix tdc-levelsuffix () "s" (interactive) 1)

(transient-define-infix tdc-infix () "An infix." :argument "--foo=" :key "f")
(transient-define-argument tdc-arg-infix () :argument "--bar=" :key "b")

(transient-augment-suffix tdc-cmd :key "q" :description "Aug")

;; -------------------------------------------------------------------------------------------------
;; The macros - layout data (Emacs's values, modulo nil as '())

(test-equal "prefix: a fresh name is a registered command"
            #t
            (not (not (command-record-named "tdc-prefix"))))
(test-equal "prefix: the object's command slot"
            'tdc-prefix
            (oref (get 'tdc-prefix 'transient--prefix) command))
(test-equal "prefix: interactive-only and the function documentation (Emacs: t nil)"
            (list #t "Docs.")
            (list (get 'tdc-prefix 'interactive-only)
                  (get 'tdc-prefix 'function-documentation)))
(test-equal "prefix: one group, its class and description"
            (list 2 'transient-column "Group" 1)
            (let ((layout (transient--get-layout 'tdc-prefix)))
              (list (vector-ref layout 0)
                    (vector-ref (car (transient--get-children 'tdc-prefix)) 0)
                    (plist-get (vector-ref (car (transient--get-children
                                                 'tdc-prefix)) 1)
                               ':description)
                    (length (transient--get-children 'tdc-prefix)))))
(test-equal "prefix: the child suffix's class and slots"
            (list 'transient-suffix "x" "Do x" 'tdc-cmd)
            (let ((child (car (vector-ref (car (transient--get-children
                                                'tdc-prefix)) 2))))
              (list (car child)
                    (plist-get (transient--suffix-props child) ':key)
                    (plist-get (transient--suffix-props child) ':description)
                    (plist-get (transient--suffix-props child) ':command))))
(test-equal "prefix: slots from macro keywords (Emacs: (tdc-slots sc 2))"
            (list 'tdc-slots 'sc 2)
            (let ((obj (get 'tdc-slots 'transient--prefix)))
              (list (oref obj command) (oref obj scope) (oref obj level))))
(test-equal "prefix: a body command is callable"
            8
            (tdc-body 4))
(test-equal "suffix: the command, its object and its documentation"
            (list 'suffix-ran 'tdc-suffix 'tdc-suffix "A suffix.")
            (list (tdc-suffix)
                  (oref (get 'tdc-suffix 'transient--suffix) command)
                  (oref (get 'tdc-suffix 'transient--suffix) command)
                  (get 'tdc-suffix 'function-documentation)))
;; Emacs: fboundp t, commandp nil, calling it answers nil.
(test-equal "suffix: a bodyless suffix with no class default is a plain function"
            (list #t #f #f)
            (list (procedure? tdc-nobody)
                  (command-record-named "tdc-nobody")
                  (tdc-nobody)))
(test-equal "suffix: augment replaces the prototype's slots"
            (list "q" 'tdc-cmd "Aug")
            (let ((o (get 'tdc-cmd 'transient--suffix)))
              (list (oref o key) (oref o command) (oref o description))))
(test-equal "group: its own layout and use by symbol"
            (list 2 'transient-column 'transient-columns 'tdc-group)
            (let* ((layout (transient--get-layout 'tdc-group))
                   (outer (car (transient--get-children 'tdc-include))))
              (list (vector-ref layout 0)
                    (vector-ref (car (transient--get-children 'tdc-group)) 0)
                    (vector-ref outer 0)
                    (car (vector-ref outer 2)))))
(test-equal "multiple groups are separate children"
            2
            (length (transient--get-children 'tdc-multi)))

;; -------------------------------------------------------------------------------------------------
;; The rich specification - every child's class, Emacs-measured

(test-equal "rich: the classes of the six children"
            (list 'transient-suffix 'transient-suffix 'transient-option
                  'transient-information 'transient-cons-option
                  'transient-switch)
            (map car (vector-ref (car (transient--get-children 'tdc-rich)) 2)))
(test-equal "rich: the numeric level, the symbol description and the info description"
            (list 2 'Description "hint")
            (let* ((children (vector-ref (car (transient--get-children
                                               'tdc-rich)) 2))
                   (props (lambda (i) (transient--suffix-props
                                       (list-ref children i)))))
              (list (plist-get (props 0) ':level)
                    (plist-get (props 1) ':description)
                    (plist-get (props 3) ':description))))
(test-equal "rich: the :cons command's argument and key"
            (list "arg" "k")
            (let* ((children (vector-ref (car (transient--get-children
                                               'tdc-rich)) 2))
                   (props (transient--suffix-props (list-ref children 4))))
              (list (plist-get props ':argument) (plist-get props ':key))))
(test-equal "rich: an option spec's argument and the switch's"
            (list "--opt=" "--aa")
            (let* ((children (vector-ref (car (transient--get-children
                                               'tdc-rich)) 2))
                   (args (map (lambda (c) (plist-get (cdr c) ':argument))
                              children)))
              (list (list-ref args 2) (list-ref args 5))))
(test-equal "inline: the generated command is Emacs's symbol and runs"
            (list #t #t 42)
            (let* ((child (car (vector-ref (car (transient--get-children
                                                 'tdc-inline)) 2)))
                   (cmd (plist-get (transient--suffix-props child) ':command))
                   (name (if (symbol? cmd) (symbol->string cmd) "")))
              (list (symbol? cmd)
                    (string-prefix-p "transient:tdc-inline:i:" name)
                    ((command-api (command-record-named name))))))
(test-equal "rich: an inferred argument command is Emacs's alias symbol"
            (list #t #t #t)
            (let* ((children (vector-ref (car (transient--get-children
                                               'tdc-rich)) 2))
                   (cmd (plist-get (transient--suffix-props
                                    (list-ref children 2)) ':command)))
              (list (symbol? cmd)
                    (string-prefix-p "transient:tdc-rich:--opt="
                                     (symbol->string cmd))
                    (eq? (command-record-named (symbol->string cmd))
                         (command-record-named
                          "transient--default-infix-command")))))
(test-equal "infix: the command is the base command's alias"
            (list #t "--foo=" "f" 'tdc-infix)
            (let ((o (get 'tdc-infix 'transient--suffix)))
              (list (not (not (command-record-named "tdc-infix")))
                    (oref o argument) (oref o key) (oref o command))))
(test-equal "argument: its alias defines a command too"
            (list #t "--bar=")
            (let ((o (get 'tdc-arg-infix 'transient--suffix)))
              (list (not (not (command-record-named "tdc-arg-infix")))
                    (oref o argument))))
(test-equal "default infix command: registered and interactive-only"
            (list #t #t)
            (list (not (not (command-record-named
                             "transient--default-infix-command")))
                  (get 'transient--default-infix-command 'interactive-only)))
(test-equal "group class: a nested vector group's class and first string child"
            (list 'transient-row "R")
            (let* ((inner (car (vector-ref (car (transient--get-children
                                                 'tdc-groupcls)) 2))))
              (list (vector-ref inner 0)
                    (car (vector-ref inner 2)))))

;; -------------------------------------------------------------------------------------------------
;; Runtime parsing - Emacs: the same conses, with a symbol command

(test-equal "parse: an argument spec becomes an option"
            (list 'transient-option "v" "Verb" "--verb=")
            (let ((c (transient-parse-suffix 'tdc-edit
                                             '("v" "Verb" "--verb="))))
              (list (car c) (plist-get (cdr c) ':key)
                    (plist-get (cdr c) ':description)
                    (plist-get (cdr c) ':argument))))
(test-equal "parse: an argument's generated command is an alias symbol"
            (list #t #t)
            (let* ((c (transient-parse-suffix 'tdc-edit '("v" "Verb" "--verb=")))
                   (cmd (plist-get (cdr c) ':command)))
              (list (symbol? cmd)
                    (eq? (command-record-named (symbol->string cmd))
                         (command-record-named
                          "transient--default-infix-command")))))
(test-equal "parse: a lambda form at run time stays a procedure (residual)"
            #t
            (let ((c (transient-parse-suffix
                      'tdc-edit
                      (list "j" "J" '(lambda () (interactive) 7)))))
              (procedure? (plist-get (cdr c) ':command))))
(test-equal "parse: a command symbol stays a symbol (Emacs: transient-suffix ... td-cmd)"
            (list 'transient-suffix 'tdc-cmd)
            (let ((c (transient-parse-suffix 'tdc-edit '("w" "W" tdc-cmd))))
              (list (car c) (plist-get (cdr c) ':command))))
(test-equal "parse: an equal sign chooses an option, a bare argument a switch"
            (list 'transient-option 'transient-switch)
            (list (car (transient-parse-suffix 'tdc-edit '("a" "A" "--aa=")))
                  (car (transient-parse-suffix 'tdc-edit '("b" "B" "--bb")))))
(test-equal "parse: a group vector is parsed as a group"
            (list 'transient-column 1)
            (let ((g (transient-parse-suffix
                      'tdc-edit #("R" ("r" "R" tdc-cmd)))))
              (list (vector-ref g 0) (length (vector-ref g 2)))))
(test-equal "parse: the \\, escape evaluates its form"
            #t
            (plist-get (cdr (transient-parse-suffix
                             'tdc-edit
                             (list "e" "E" "--e" ':if
                                   (list (string->symbol ",") '(= 1 1)))))
                       ':if))
(test-equal "parse: a prefix object is accepted in place of its symbol"
            'tdc-cmd
            (let ((c (transient-parse-suffix (get 'tdc-prefix 'transient--prefix)
                                             '("w" "W" tdc-cmd))))
              (plist-get (cdr c) ':command)))
(test-equal "parse-suffixes maps over its list"
            2
            (length (transient-parse-suffixes
                     'tdc-edit '(("p" "P" tdc-cmd) ("q" "Q" "--qq")))))

;; -------------------------------------------------------------------------------------------------
;; Edit - every step measured on Emacs 31.1 with the same calls

(transient-append-suffix 'tdc-edit "x" '("z" "Do z" tdc-cmd))
(transient-append-suffix 'tdc-edit "x" '("a" "A2" "--bb") #t)
(transient-replace-suffix 'tdc-edit "z" '("y" "Y" tdc-cmd))
(transient-remove-suffix 'tdc-edit "y")

(test-equal "edit: find by command, by key and the remaining keys in order"
            (list 'tdc-cmd "x" '("x" "a" "a"))
            (list (plist-get (transient--suffix-props
                              (transient-get-suffix 'tdc-edit 'tdc-cmd))
                             ':command)
                  (plist-get (transient--suffix-props
                              (transient-get-suffix 'tdc-edit "x"))
                             ':key)
                  (map (lambda (c) (plist-get (cdr c) ':key))
                       (vector-ref (car (transient--get-children 'tdc-edit)) 2))))
(test-equal "edit: suffix-put replaces a property"
            "New desc"
            (begin
              (transient-suffix-put 'tdc-edit "x" ':description "New desc")
              (plist-get (transient--suffix-props
                          (transient-get-suffix 'tdc-edit "x"))
                         ':description)))
;; Emacs: the old ("a" ...) is removed, the new one inserted before "x":
;; ((transient-switch :key "a" :description "A2" ...) (suffix :key "x" ...)).
(test-equal "edit: a conflicting key is replaced unless KEEP-OTHER"
            '("a" "x")
            (begin
              (transient-insert-suffix 'tdc-conflict "x" '("a" "A2" "--bb"))
              (map (lambda (c) (plist-get (cdr c) ':key))
                   (vector-ref (car (transient--get-children
                                     'tdc-conflict)) 2))))
(test-equal "edit: a missing suffix's error is Emacs's"
            "zzz not found in tdc-edit"
            (guard (e (#t (error-message-string e)))
              (transient-get-suffix 'tdc-edit "zzz")
              #f))
(test-equal "edit: a missing LOC in an insert is a message, not an error"
            "Cannot insert (\"k\" \"K\" tdc-cmd) into tdc-edit; nope not found"
            (transient-insert-suffix 'tdc-edit "nope" '("k" "K" tdc-cmd)))
(test-equal "edit: the same failure signals when the option says so"
            "Cannot insert (\"k\" \"K\" tdc-cmd) into tdc-edit; nope not found"
            (parameterize ((transient-error-on-insert-failure #t))
              (guard (e (#t (error-message-string e)))
                (transient-insert-suffix 'tdc-edit "nope" '("k" "K" tdc-cmd))
                #f)))
(test-assert "edit: a group cannot be a suffix's sibling"
             (parameterize ((transient-error-on-insert-failure #t))
               (guard (e (#t (string-suffix-p
                              "suffixes and groups cannot be siblings"
                              (error-message-string e))))
                 (transient-insert-suffix
                  'tdc-edit "x" #("Sub" ("s" "S" tdc-cmd)))
                 #f)))
;; Emacs: ([transient-columns nil ([transient-column (:description "In") ...])])
(test-equal "edit: inline-group replaces the include with its children"
            (list 'transient-columns 'transient-column)
            (begin
              (transient-inline-group 'tdc-pinline 'tdc-ig)
              (let* ((outer (car (transient--get-children 'tdc-pinline)))
                     (inner (car (vector-ref outer 2))))
                (list (vector-ref outer 0) (vector-ref inner 0)))))
(test-equal "edit: set-default-level answers the level and stores it"
            (list 3 3)
            (list (transient-set-default-level 'tdc-levelsuffix 3)
                  (oref (get 'tdc-levelsuffix 'transient--suffix) level)))

;; -------------------------------------------------------------------------------------------------
;; Old layouts - Emacs's own upgrade answers

(put 'tdc-v1 'transient--layout
     (list (vector 5 'transient-column '(:description "g")
                   (list (list 'transient-suffix ':key "x" ':command 'tdc-cmd)))))
(test-equal "upgrade: a version-1 four-element vector gains :level and a version-2 frame"
            (vector 2 #f
                    (list (vector 'transient-column
                                  '(:description "g" :level 5)
                                  (list (list 'transient-suffix
                                              ':key "x" ':command 'tdc-cmd)))))
            (transient--get-layout 'tdc-v1))
(put 'tdc-v2 'transient--layout
     (list (vector 'transient-columns '(:description "e")
                   (list (list 'transient-suffix ':key "x" ':command 'tdc-cmd)))))
(test-equal "upgrade: the emoji-era three-element vector"
            (vector 2 #f
                    (list (vector 'transient-columns '(:description "e")
                                  (list (list 'transient-suffix
                                              ':key "x" ':command 'tdc-cmd)))))
            (transient--get-layout 'tdc-v2))
(put 'tdc-v3 'transient--layout '((7 transient-row (:description "r"))))
(test-equal "upgrade: a three-element list gains :level and stays a cons"
            (vector 2 #f
                    (list (cons 'transient-row '(:description "r" :level 7))))
            (transient--get-layout 'tdc-v3))
(test-equal "layout: an unsupported version signals"
            "Unsupported layout version 3 for tdc-v4"
            (begin
              (put 'tdc-v4 'transient--layout (vector 3 'x))
              (guard (e (#t (error-message-string e)))
                (transient--get-layout 'tdc-v4) #f)))
(test-equal "layout: a name with no layout signals"
            "Not a transient prefix command or group definition: tdc-none"
            (guard (e (#t (error-message-string e)))
              (transient--get-layout 'tdc-none) #f))

(test-end "schemacs_transient_define")
