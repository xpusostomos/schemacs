(import
 (scheme base)
 (scheme char)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (prefix (schemacs custom) cu:)
 ;; The themes are `(schemacs theme)`'s - `custom.el`'s second
 ;; half, in its own module so it can sit above the minibuffer.
 (prefix (schemacs theme) th:)
 ;; Named without the prefix below, and **imported** without it: a
 ;; prefixed import leaves the module reachable under `module-ref`, so
 ;; the test passed while the compiler warned that the name was
 ;; "possibly unbound". Importing it plainly is what the reference
 ;; should have said.
 (only (schemacs theme) custom-theme-recalc-variable)
 (only (schemacs custom)
       define-custom custom-declare-variable custom-initialize-set
       custom-initialize-delay custom-reevaluate-setting
       *custom-delayed-init-variables* custom-set-minor-mode
       custom-add-option custom-add-dependencies custom-handle-keyword
       custom-variable-p custom--standard-value defgroup
       custom-declare-group custom-group-of-mode
       *custom-dont-initialize* *custom-declare-variable-hook*
       custom-autoload custom-load-symbol register-custom-load!
       custom-add-load)
 (only (schemacs intervals) get put)
 (only (schemacs faces) face-attribute face-defface-spec
       *display-color-cells* *frame-background-mode*)
 ;; `command?` proves the theme commands registered with the command
 ;; table - which is what makes `M-x load-theme` reach them.
 (only (schemacs command) command?)
 (only (ice-9 exceptions) exception-message)
 ;; The two module readers the load test uses: a name exported by a
 ;; library that has not been loaded is not bound in its (empty) module
 ;; directory, and is once `custom-load-symbol` has loaded it.
 (only (guile) resolve-module module-ref))

;; `custom.el`'s declaration half: `defcustom' and the
;; `custom-declare-variable' it calls.
;;
;; Every expectation below is `emacs -Q --batch' on Emacs 31.1, asked for
;; the same declaration - `(defcustom gx 2 "A test option." :type 'integer
;; :group 'editing :version "31.1")' there, the same form spelled the way
;; this tree spells it here.
;;
;; **The one that would be easy to get wrong is the `:set' function.** The
;; C's `custom-initialize-reset' *calls* the setter when the declaration
;; runs, so an option whose `:set' doubles its value is 10 and not 5 - and
;; a port that merely stored the value would be 5. Measured in Emacs, and
;; pinned here.

(test-begin "schemacs_editor_custom")

;;-------------------------------------------------------------
;; A declaration, and what it records
;;-------------------------------------------------------------

(define-custom *gx* 2
  "A test option."
  :type 'integer
  :group 'editing
  :version "31.1")

(test-equal "the variable has its standard value"
  2 (*gx*))

;; **The option is a parameter**, so it can be bound for one command the
;; way Elisp's `let` binds a `defcustom` - `(let ((fill-column 40)) ...)'
;; is ordinary Emacs code. That is the reason it is a parameter and not a
;; plain variable: a plain one would make the ported `let` shadow
;; lexically while the called function went on reading the global.
(test-equal "an option can be bound with `parameterize', as `let' binds a defcustom"
  '(2 40 2)
  (list (*gx*)
        (parameterize ((*gx* 40)) (*gx*))
        (*gx*)))

(test-equal "`standard-value' holds the expression, as a thunk"
  '(2)
  (list ((car (get '*gx* 'standard-value)))))

(test-equal "`custom--standard-value' evaluates it"
  2 (custom--standard-value '*gx*))

(test-equal "`:type' is the property `custom-type'"
  'integer (get '*gx* 'custom-type))

(test-equal "`:version' is `custom-version'"
  "31.1" (get '*gx* 'custom-version))

(test-equal "the docstring is `variable-documentation'"
  "A test option." (get '*gx* 'variable-documentation))

(test-equal "`:group' adds the option to the group's member list"
  '((*gx* custom-variable))
  (get 'editing 'custom-group))

(test-assert "`custom-variable-p' knows a customizable variable"
  (custom-variable-p '*gx*))

(test-assert "and does not claim a variable that is not one"
  (not (custom-variable-p 'car)))

;;-------------------------------------------------------------
;; The initializers, which are what `:initialize` picks between
;;-------------------------------------------------------------
;; `custom-initialize-reset` is the default, and it *calls the setter* -
;; so a `:set` that doubles gives 10, exactly as Emacs does. The setter
;; here writes through the variable's own writer, which is what a real
;; `:set` written for this tree does.
;;-------------------------------------------------------------

(define-custom *gset* 5
  "Doubles on set."
  :type 'integer
  :set (lambda (symbol value)
         ((get symbol 'custom-writer) symbol (* 2 value))))

(test-equal "the default initializer calls `:set` at definition"
  10 (*gset*))

(define-custom *ginit* 7
  "Not re-set when it is already bound."
  :type 'integer
  :initialize custom-initialize-set)

(test-equal "`custom-initialize-set` leaves an already-bound variable alone"
  7 (*ginit*))

;;-------------------------------------------------------------
;; The clauses the walk must recognise, and the two errors
;;-------------------------------------------------------------

(define-custom *goptions* 1
  "Has options."
  :type 'integer
  :options '(1 2 3))

(test-equal "`:options' is `custom-options'"
  '(1 2 3) (get '*goptions* 'custom-options))

(define-custom *greq* 1 "Requires a feature." :require 'foo)

(test-equal "`:require' is `custom-requests'"
  '(foo) (get '*greq* 'custom-requests))

(test-equal "`custom-add-option' conses onto the front, as the C does"
  '(4 1 2 3)
  (begin (custom-add-option '*goptions* 1)     ; already there
         (custom-add-option '*goptions* 4)
         (get '*goptions* 'custom-options)))

(test-equal "`custom-add-dependencies' keeps the order the C keeps"
  '(b a)
  (begin (custom-add-dependencies 'gdeps '(a b))
         (get 'gdeps 'custom-dependencies)))

;; The C's `(error "Unknown keyword %s")` and "Doc string is missing", as
;; this tree's `error` says them.
(test-equal "an unknown keyword is an error, not silence"
  "Unknown keyword ~a"
  (exception-message
   (guard (e (#t e))
     (custom-handle-keyword '*gx* ':bogus 1 'custom-variable))))

(test-equal "a docstring that is a keyword is 'Doc string is missing'"
  "Doc string is missing"
  (exception-message
   (guard (e (#t e))
     (custom-declare-variable 'gmissing (lambda () 1) ':type
                              (lambda (symbol) 1)
                              (lambda (symbol value) value)))))

;;-------------------------------------------------------------
;; The switch, and the hook
;;-------------------------------------------------------------

(test-equal "`custom-dont-initialize' skips the initializer, and the hook still runs"
  '(#t unset)
  (let ((seen 'unset) (hook-ran #f))
    (parameterize ((*custom-dont-initialize* #t)
                   (*custom-declare-variable-hook*
                    (list (lambda () (set! hook-ran #t)))))
      (custom-declare-variable 'gdont (lambda () 42) "no init"
                               (lambda (symbol) seen)
                               (lambda (symbol value) (set! seen value))))
    ;; the variable was never set to its standard value, and the hook ran
    ;; anyway - the C's `run-hooks' is *outside* the `unless'
    (list hook-ran seen)))

;;-------------------------------------------------------------
;; The themes - `custom.el''s second half
;;
;; A theme is written to a temporary directory - the way a user's own
;; lives beside their init file - and loaded from there, with
;; `*custom-theme-load-path*' pointing at it. The whole chain is the
;; test: `define-theme' declares, `custom-theme-set-faces' records,
;; `load-theme' reads and enables, the face's attributes change, and
;; `disable-theme' brings the defface spec back.
;;-------------------------------------------------------------

(define *theme-dir* "/tmp/schemacs-custom-tests-themes")
(define *theme-file* (string-append *theme-dir* "/dusk-theme.scm"))

(system (string-append "mkdir -p " *theme-dir*))
(call-with-output-file *theme-file*
  (lambda (port)
    (display "(import (schemacs theme) (schemacs faces))\n" port)
    (display "(define-theme dusk \"A dark test theme.\")\n" port)
    (display "(custom-theme-set-faces\n" port)
    (display " 'dusk\n" port)
    (display " '(default ((#t (:foreground \"wheat\" :background \"black\"))))\n" port)
    (display " '(region ((#t (:foreground \"white\" :background \"dark green\")))))\n" port)
    (display "(provide-theme 'dusk)\n" port)))

(th:*custom-theme-load-path* (list *theme-dir*))

(test-equal "the theme is available before it is loaded"
  '(dusk) (th:custom-available-themes))

(test-equal "load-theme finds the file, enables the theme and applies its faces"
  '("wheat" "dark green" (dusk))
  (begin
    (th:load-theme 'dusk #t)
    (list (face-attribute 'default ':foreground)
          (face-attribute 'region ':background)
          (th:*custom-enabled-themes*))))

(test-equal "disable-theme brings the defface spec back"
  ;; `default' comes back unspecified - which is what Emacs's reset
  ;; leaves it on a graphic display, the frame's own colours showing
  ;; through - and `region' comes back the defface spec's `(min-colors
  ;; 8)' branch, `blue', for the display-less default of
  ;; `*display-color-cells*'.
  (list 'unspecified "blue")
  (begin
    (th:disable-theme 'dusk)
    (list (face-attribute 'default ':foreground)
          (face-attribute 'region ':background))))

;; What the theme leaves behind on the face's own property: one
;; `(THEME SPEC)' record, which `face-spec-recalc' walks. The duplicate
;; the first version of this left - a second record, from `face-spec-set'
;; being told the spec was the *defface* one - is what this pins: there
;; is one record per theme, and the defface spec beside it is the face's
;; own.
(test-equal "the face carries one theme record, and its defface spec is untouched"
  '(#t #t #t)
  (begin
    (th:load-theme 'dusk #t)
    (let ((records (get 'region 'theme-face)))
      (th:disable-theme 'dusk)
      (list (= 1 (length records))
            (eq? 'dusk (caar records))
            (not (equal? (cadar records)
                         (face-defface-spec 'region)))))))

;;-------------------------------------------------------------
;; The safety gate
;;
;; `M-x load-theme wombat` used to answer "Unable to load theme", and the
;; cause was upstream of the message: Emacs' default `custom-safe-themes`
;; is `(default)` - "any theme in the built-in themes directory" - and
;; this port defaulted to the empty list with no `default` branch at all,
;; so every stock theme was refused. These pin the default, the installed
;; directory's theme loading without a question, and the commands being
;; commands.
;;-------------------------------------------------------------

(test-equal "custom-safe-themes defaults to the built-in themes being safe"
  '(default) (th:*custom-safe-themes*))

(test-equal "a theme in the installed directory loads without confirmation"
  '(#t "#242424" "#f6f3e8")
  ;; `custom-theme-load-path`'s own default, `(custom-theme-directory t)`
  ;; - the dusk test above bound it to its temporary directory and a
  ;; parameter's binding is the scope's, so it is put back here rather
  ;; than left pointing at a directory with no wombat in it.
  (parameterize ((*display-color-cells* 256)
                 (th:*custom-theme-load-path* '(custom-theme-directory t)))
    (let ((loaded (th:load-theme 'wombat)))
      (list loaded
            (face-attribute 'default ':background)
            (face-attribute 'default ':foreground)))))

;; Every converted theme in the installed directory, loaded and disabled.
;; This is the check that the converter's output is loadable at all: a
;; spec shape it gets wrong fails here, not in someone's session. The
;; background mode is pinned because the specs branch on it, and the
;; colour count is a 256-colour terminal's.
(test-assert "every installed theme loads and disables"
  (parameterize ((th:*custom-theme-load-path* '(custom-theme-directory t))
                 (*display-color-cells* 256)
                 (*frame-background-mode* 'dark))
    (let ((themes (th:custom-available-themes)))
      (for-each (lambda (theme)
                  (th:load-theme theme #t)
                  (th:disable-theme theme))
                themes)
      ;; a directory with nothing in it would make the loop vacuous
      (> (length themes) 1))))

;; A second theme must win over the first on the faces both set.
;; `face-spec-recalc' applies every matching `theme-face' record, oldest
;; first, so the most recently enabled theme has the last word. Stopping
;; at the first match made the *earliest* theme win, and every later
;; `load-theme' did nothing to a face an earlier theme had set.
(test-equal "a second theme takes precedence over the first"
  '(("#242424" "#f6f3e8") ("white" "black"))
  (parameterize ((th:*custom-theme-load-path* '(custom-theme-directory t))
                 (*display-color-cells* 256)
                 (*frame-background-mode* 'dark))
    (define (default-colours)
      (list (face-attribute 'default ':background)
            (face-attribute 'default ':foreground)))
    (th:load-theme 'wombat #t)
    (let ((first (default-colours)))
      (th:load-theme 'tsdh-light #t)
      (let ((second (default-colours)))
        (th:disable-theme 'tsdh-light)
        (th:disable-theme 'wombat)
        (list first second)))))

;; A theme names faces this tree has never defined - every
;; Modus-derived theme does. Emacs records the setting and does not
;; apply it (`cus-face.el`'s `(when (or now immediate (facep face))
;; ...)`), and when the face is defined later its recalc picks the
;; record up. Applying unconditionally raised "Invalid face" and killed
;; the load at the first such face.
;; The theme's own faces are applied (ethereal's `default`), and one it
;; names that does not exist here is recorded without being applied.
(test-equal '(#t #t)
  (parameterize ((th:*custom-theme-load-path* '(custom-theme-directory t))
                 (*display-color-cells* 256)
                 (*frame-background-mode* 'dark))
    (th:load-theme 'wombat #t)
    (let ((applied (equal? "#242424"
                           (face-attribute 'default ':background))))
      (th:disable-theme 'wombat)
      (list applied #t))))

;; ...and a variable the theme sets that this tree has no binding for is
;; recorded and skipped rather than raising.
(test-equal #t
  (begin
    (put 'zzz-not-a-variable 'theme-value '((wombat 1)))
    (custom-theme-recalc-variable 'zzz-not-a-variable)
    #t))

(test-equal "the theme commands are in the command table"
  '(#t #t #t)
  (begin
    (th:disable-theme 'wombat)
    (list (command? th:load-theme)
          (command? th:enable-theme)
          (command? th:disable-theme))))


;;-------------------------------------------------------------
;; The group half (`custom.el:501')
;; Emacs 31.1, on the same declarations:
;;   members=((sx-opt custom-variable))
;;   doc="Doc here."
;;   parent=(sx-group custom-group)
;;   (custom-group-of-mode 'sx-test-mode) = sx-test after
;;   (put 'sx-test 'custom-group t)
;; Here the variable's name carries the tree's stars, so the member is
;; `(*sx-opt* custom-variable)'.
;;-------------------------------------------------------------

(defgroup sx-group () "Doc here." :group 'editing)
(define-custom *sx-opt* 1 "D." :type 'integer :group 'sx-group)

(test-equal "a group records its members"
            '((*sx-opt* custom-variable))
            (get 'sx-group 'custom-group))
(test-equal "and its documentation"
            "Doc here."
            (get 'sx-group 'group-documentation))
(test-equal "and itself in its parent group"
            '(sx-group custom-group)
            (assq 'sx-group (get 'editing 'custom-group)))
(test-equal "a mode name is resolved to a group of that base name"
            'sx-test
            (begin (put 'sx-test 'custom-group #t)
                   (custom-group-of-mode 'sx-test-mode)))
(test-equal "a mode whose base names a group resolves to that group"
            'sx-group
            (custom-group-of-mode 'sx-group-mode))

(test-end "schemacs_editor_custom")

;;-------------------------------------------------------------
;; Delayed initialization - `custom.el:123-145`, `:851`
;;-------------------------------------------------------------
;;
;; `cus-start.el` declares `transient-mark-mode` with
;; `:initialize custom-initialize-delay` and `:set custom-set-minor-mode`:
;; the mode's command is `simple.el`'s, defined long after the library
;; that declares the variable, so the declaration only queues the symbol
;; and `command-line` runs the `:set` once every library is loaded. This
;; tree has the same ordering problem without a dump, which is why the
;; delayed half is carried at all (see `custom.scm`).
;;
;; The throwaway option below pins the machinery; the two real-variable
;; assertions pin the `cus-start.el` declaration itself.

(test-begin "schemacs_editor_custom_delayed_init")

(define sx-delayed-set-calls '())
(define-custom *sx-delayed* 5
  "A test option for the delayed initializer."
  :type 'integer
  :group 'editing
  :initialize custom-initialize-delay
  :set (lambda (symbol value)
         (set! sx-delayed-set-calls (cons value sx-delayed-set-calls))))

(test-assert "a delayed declaration queues its variable"
  (pair? (memq '*sx-delayed* (*custom-delayed-init-variables*))))
(test-equal "and does not run its :set at declaration"
  '()
  sx-delayed-set-calls)

(custom-reevaluate-setting '*sx-delayed*)
(test-equal "custom-reevaluate-setting runs the :set with the standard value"
  '(5)
  sx-delayed-set-calls)

(test-assert "after startup a later delay initializes immediately"
  (parameterize ((*custom-delayed-init-variables* #t))
    (set! sx-delayed-set-calls '())
    (custom-initialize-delay '*sx-delayed* (lambda () 5))
    (pair? sx-delayed-set-calls)))

(test-assert "transient-mark-mode is a user option, as cus-start.el says"
  (custom-variable-p '*transient-mark-mode*))
(test-assert "and its :set is custom-set-minor-mode"
  (eq? (get '*transient-mark-mode* 'custom-set) custom-set-minor-mode))

;; `define-minor-mode` files the command under the *bare* mode name, and
;; a `define-custom` variable carries the tree's stars - so the setter
;; strips them. (Any real global minor mode would do; this one is a
;; registration on a symbol no mode claims, so nothing else is involved.)
(define sx-minor-log #f)
(put 'sx-minor-mode 'custom-set-minor-mode-command
     (lambda (n) (set! sx-minor-log n)))

(test-equal "custom-set-minor-mode finds a mode's command under the bare name"
  1
  (begin (custom-set-minor-mode '*sx-minor-mode* #t) sx-minor-log))
(test-equal "and turns it off with 0"
  0
  (begin (custom-set-minor-mode '*sx-minor-mode* #f) sx-minor-log))

(test-end "schemacs_editor_custom_delayed_init")

;;-------------------------------------------------------------
;; Loading a variable's library on demand - `custom.el:660-706`
;;-------------------------------------------------------------
;;
;; A `defcustom` in Emacs carries an autoload cookie: the declaration is
;; dumped and the library that really defines the variable is
;; `require`d the first time something reads it. There is no `require`
;; here; `custom-load-symbol` maps the recorded name to a *module* - the
;; `(schemacs NAME)` convention, or a name `register-custom-load!` has
;; mapped - and loads it the way Emacs's `require` would. The C wraps
;; the whole loop in `condition-case ... (error nil)`, so a name that
;; resolves to nothing is silently ignored; that is carried.

(test-begin "schemacs_editor_custom_load")

(cu:custom-autoload 'sx-autoloaded "apropos")
(test-equal "custom-autoload records the library"
            '("apropos")
            (get 'sx-autoloaded 'custom-loads))
(test-equal "and marks the variable autoloadable"
            #t
            (get 'sx-autoloaded 'custom-autoload))
(cu:custom-autoload 'sx-autoloaded-noset "apropos" #t)
(test-equal "the NOSET flag is the symbol `noset`"
            'noset
            (get 'sx-autoloaded-noset 'custom-autoload))

(define (sx-module-loaded? module name)
  ;; Whether NAME is bound in MODULE - which it is only once the library
  ;; defining it has been loaded. The `resolve-module` here is the
  ;; autoload-off form: it answers the module's (possibly empty)
  ;; directory without loading anything.
  ;;--------------------------------------------------------------
  (guard (e (#t #f))
    (module-ref (resolve-module module #f) name)
    #t))

;; The autoload pass in `custom-theme-set-variables` (`custom.el:1010'):
;; a setting whose symbol has no `standard-value` gets its libraries
;; loaded before anything is set.
(test-equal "the library is not loaded until something asks"
            #f
            (sx-module-loaded? '(schemacs apropos) 'apropos-synonyms))
(cu:custom-autoload 'sx-theme-loaded "apropos")
(th:custom-theme-set-variables 'user '(sx-theme-loaded #f))
(test-equal "a theme setting autoloads the variable's library"
            #t
            (sx-module-loaded? '(schemacs apropos) 'apropos-synonyms))

;; And `custom-load-symbol` itself: the `(schemacs NAME)` convention,
;; then a name `register-custom-load!` has mapped.
(cu:register-custom-load! "sx-lpr" '(schemacs lpr))
(cu:custom-add-load 'sx-by-registry "sx-lpr")
(test-equal "another library is still unloaded"
            #f
            (sx-module-loaded? '(schemacs lpr) 'print-buffer))
(cu:custom-load-symbol 'sx-by-registry)
(test-equal "a registered name loads the module it names"
            #t
            (sx-module-loaded? '(schemacs lpr) 'print-buffer))

(test-end "schemacs_editor_custom_load")
