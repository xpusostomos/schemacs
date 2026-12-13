;; Tests for `(schemacs transient)' tranche 1: the options, the faces,
;; the persistence of values/levels/history, and the object class
;; hierarchy of GNU Emacs's `lisp/transient.el' (the built-in copy,
;; v0.13.9-11-gc851a68-builtin).
;;
;; The persistence expectations are Emacs 31.1's own answers: the
;; exact bytes `transient--pp-to-file` writes (measured with
;; `(transient--pp-to-file ...)' in `emacs -Q --batch'), and the value
;; `read` gives back.
(import
 (scheme base)
 (only (schemacs font-lock) font-lock-keywords-alist)
 (only (srfi 64) test-assert test-equal test-eq test-begin test-end)
 (only (schemacs transient)
       transient-version
       transient-display-buffer-action
       transient-show-menu transient-enable-menu-navigation
       transient-align-variable-pitch
       transient-default-level transient-save-history
       transient-values-file transient-history-limit
       transient-values transient-save-values
       transient--read-file-contents transient--pp-to-file
       transient-prefix-object transient-suffix-object
       transient-active-prefix
       transient-common-command-prefix transient-common-commands
       transient-base-map transient-map transient-edit-map
       transient-sticky-map transient-predicate-map
       transient-resume-mode-map transient--get-layout
       transient-show-popup transient-enable-popup-navigation
       transient-object transient-prefix transient-child transient-suffix
       transient-information transient-information*
       transient-infix transient-argument transient-switch transient-option
       transient-variable transient-switches transient-files
       transient-value-preset transient-describe-target transient-group
       transient-column transient-row transient-columns transient-subgroups
       <transient-suffix> <transient-value-preset>
       <transient-describe-target>
       transient-show-common-commands
       transient-define-suffix transient-define-prefix
       transient-noop transient-show transient-help
       transient-toggle-level-limit transient-toggle-common
       transient-toggle-docstrings transient-toggle-debug
       transient--showp transient--helpp transient--docsp
       transient--all-levels-p transient--refreshp
       transient--debug-enabled
       transient-default-value transient-prompt transient-infix-value
       transient-infix-set transient-prefix-set transient-arg-value
       transient--extract-value transient--get-wrapped-value
       transient-args transient--maybe-set-value
       transient-option transient-switch transient-switches
       transient--history-key transient--history-push
       transient--history-init transient-scope transient-init-return
       transient-history
       transient-format transient-format-key transient-format-description
       transient-format-value transient--insert-group
       transient--maybe-pad-keys transient--active-suffixes
       transient--get-description transient--column-stops
       transient--align-to transient--mapn transient--seq-reductions-from
       transient-get-summary
       transient-show-help transient--goto-argument-description
       transient-bind-q-to-quit transient-rebind-quit-commands
       transient-substitute-key-function
       transient-quit-one transient-quit-seq
       transient-init-value
       transient--edebug-command-p transient--suspend-text-conversion-style
       transient--suspend-which-key-mode transient-font-lock-keywords
       transient-lisp-variable transient-cons-option
       *transient--pending-group* *transient--prefix*)
 (only (schemacs core eieio) oref oset slot-boundp eieio-object-p
       eieio-object-class eieio--unbound)
 (only (schemacs custom) custom-variable-p)
 (only (schemacs faces) facep)
 (only (schemacs symbol-props) get put)
 (only (schemacs keymap) lookup-key define-key make-sparse-keymap)
 (only (schemacs character) kbd)
 (only (schemacs fns) plist-get substring-no-properties)
 (only (schemacs subr) error-message-string with-temp-buffer)
 (only (schemacs textprop) get-text-property)
 (only (schemacs command) define-command)
 (only (schemacs editfns) *inhibit-message* buffer-string insert goto-char
       point-min point)
 (only (schemacs keyboard) *unread-command-events*
       command-error-function command-error-default-function)
 (only (schemacs buffer) allocate-buffer current-buffer
       with-current-buffer set-buffer-local-value! buffer-local-value)
 (only (schemacs cus-edit) customize-set-variable)
 (only (schemacs simple) *this-command*)
 (only (guile) getpid resolve-module string-contains))

(test-begin "schemacs_transient_tranche1")

;; -------------------------------------------------------------------------------------------------
;; Options

(test-equal "the version string"
            "v0.13.9-11-gc851a68-builtin"
            transient-version)
(test-assert "an option is a custom variable"
             (custom-variable-p 'transient-show-menu))
(test-equal "transient-show-menu defaults to t"
            #t
            (transient-show-menu))
(test-equal "transient-enable-menu-navigation defaults to verbose"
            'verbose
            (transient-enable-menu-navigation))
(test-equal "transient-default-level defaults to the prefix level, 4"
            4
            (transient-default-level))
(test-equal "transient-save-history defaults to t"
            #t
            (transient-save-history))
(test-equal "the history limit defaults to 10"
            10
            (transient-history-limit))
(test-assert "an option is listed in its group"
             (pair? (assq 'transient-show-menu
                          (get 'transient 'custom-group))))
;; Emacs's default (`transient.el:195'): the menu is a SIDE window at the
;; bottom of the selected frame, so it spans the frame's whole width when
;; the main area is split left and right. `display-buffer-below-selected'
;; (the stand-in while side windows were unported) split the selected
;; window instead and gave a band only under one column.
(test-equal "the display action is Emacs's bottom side window"
            '(display-buffer-in-side-window
              (side . bottom) (dedicated . #t) (inhibit-same-window . #t))
            (transient-display-buffer-action))

;; The two obsolete aliases share the new option's parameter object,
;; which is what the tree's `define-obsolete-variable-alias' does.
(test-assert "transient-show-popup aliases transient-show-menu"
             (eq? transient-show-popup transient-show-menu))
(test-assert "transient-enable-popup-navigation aliases the navigation option"
             (eq? transient-enable-popup-navigation
                  transient-enable-menu-navigation))

;; -------------------------------------------------------------------------------------------------
;; Faces

(test-assert "a face was defined"
             (facep 'transient-heading))
(test-assert "the key faces were defined"
             (and (facep 'transient-key) (facep 'transient-key-stay)
                  (facep 'transient-key-exit)))

;; -------------------------------------------------------------------------------------------------
;; Persistence

(define %tmpdir
  (let ((d (string-append "/tmp/schemacs-transient-test-"
                          (number->string (getpid)))))
    d))

;; `%tmpdir' is made by `transient--pp-to-file's `make-directory'.
(test-equal "a value is written with pp-28 and read back"
            '((a 1 "x") (b . 2) (c (:k . v)))
            (let ((file (string-append %tmpdir "/values.el")))
              (transient--pp-to-file
               '((b . 2) (a 1 "x") (c (:k . v)))
               file)
              (transient--read-file-contents file)))

(test-equal "the written bytes are Emacs's"
            "((a 1 \"x\")\n (b . 2)\n (c\n  (:k . v)))\n"
            (let ((file (string-append %tmpdir "/bytes.el"))
                  (port (open-output-string)))
              (transient--pp-to-file
               '((b . 2) (a 1 "x") (c (:k . v)))
               file)
              (call-with-input-file file
                (lambda (in)
                  (let loop ((c (read-char in)))
                    (if (eof-object? c)
                        (get-output-string port)
                        (begin (write-char c port) (loop (read-char in)))))))))

(test-equal "a missing file reads as nil"
            #f
            (transient--read-file-contents
             (string-append %tmpdir "/does-not-exist.el")))

(test-equal "transient-save-values writes transient-values to its option's file"
            '((x 1))
            (let ((file (string-append %tmpdir "/saved.el")))
              (set! transient-values '((x 1)))
              (parameterize ((transient-values-file file))
                (transient-save-values))
              (transient--read-file-contents file)))

;; -------------------------------------------------------------------------------------------------
;; Classes

(test-equal "a suffix's initargs and defaults"
            '("x" " %k %d" #f)
            (let ((o (transient-suffix ':key "x" ':command 'foo)))
              (list (oref o key) (oref o format) (oref o definition))))
(test-equal "an information object's key and format"
            '(" " " %k %d" "hi")
            (let ((o (transient-information ':description "hi")))
              (list (oref o key) (oref o format) (oref o description))))
(test-equal "an information* object's format"
            " %d"
            (oref (transient-information* ':description "hi") format))
(test-equal "an option's argument, format and transient flag"
            '("--foo=" " %k %d (%v)" #t)
            (let ((o (transient-option ':argument "--foo=" ':key "f")))
              (list (oref o argument) (oref o format) (oref o transient))))
(test-equal "a switch's class defaults"
            '(" %k %d (%v)" #t)
            (let ((o (transient-switch ':argument "--bar" ':key "b")))
              (list (oref o format) (oref o transient))))
;; Emacs's own `transient-files' passes an *empty* slot list and then
;; a list that looks like slots; EIEIO takes the second list for a
;; class option (they are dead), so `key'/`argument' are unbound on a
;; fresh object and `multi-value'/`reader' keep the parent's nil
;; initforms. Measured on Emacs 31.1: `((key) (argument)
;; (multi-value . t) (reader . t) (command . t))'.
(test-equal "the files class's swallowed slot list, as in Emacs"
            '(#f #f #t #t #f #f)
            (let ((o (transient-files ':command 'files)))
              (list (slot-boundp o 'key) (slot-boundp o 'argument)
                    (slot-boundp o 'multi-value) (slot-boundp o 'reader)
                    (oref o multi-value) (oref o reader))))
(test-equal "a value preset's := initarg"
            '(foo #t)
            (let ((o (transient-value-preset ':key "s" ':command 'preset
                                             ':= 'foo)))
              (list (oref o set) (oref o transient))))
(test-equal "a describe target defaults to suspending"
             'transient--do-suspend
             (oref (transient-describe-target ':command 'describe) transient))
(test-assert "an abstract class's constructor refuses"
             (guard (e (#t #t)) (transient-object) #f))
(test-assert "a concrete subclass of an abstract class instantiates"
             (let ((o (transient-column ':description "group"))) #t))

(test-end "schemacs_transient_tranche1")

;; -------------------------------------------------------------------------------------------------
;; Tranche 3: Variables, Identities and Keymaps (`transient.el:1899'-`:2509')
;;
;; Every expectation here is Emacs 31.1's own answer, measured with
;; `emacs -Q --batch' on the same values (the layout's key strings, the
;; keymap lookups, and the error text included).

(test-begin "schemacs_transient_tranche3")

(define tranche3-module (resolve-module '(schemacs transient)))
(define prefix-param
  (@@ (schemacs transient) *transient--prefix*))
(define pending-suffix-param
  (@@ (schemacs transient) *transient--pending-suffix*))
(define make-transient-map
  (@@ (schemacs transient) transient--make-transient-map))

(test-eq "prefix-object: nil without a transient"
         #f (transient-prefix-object))
(test-assert "prefix-object: the current prefix when one is bound"
  (let ((p (transient-prefix ':command 'pp)))
    (parameterize ((prefix-param p))
      (eq? (transient-prefix-object) p))))
(test-assert "prefix-object: the prefix being set up wins (`or' order)"
  (let ((current (transient-prefix ':command 'cc))
        (setup (transient-prefix ':command 'ss)))
    (module-set! tranche3-module 'transient-current-prefix current)
    (parameterize ((prefix-param setup))
      (eq? (transient-prefix-object) setup))))
(test-assert "prefix-object: with no prefix being set up, the invoked one"
  (let ((current (transient-prefix ':command 'cc)))
    (module-set! tranche3-module 'transient-current-prefix current)
    (parameterize ((prefix-param #f))
      (eq? (transient-prefix-object) current))))
(module-set! tranche3-module 'transient-current-prefix #f)

(test-eq "active-prefix: nil when no transient is shown"
         #f (transient-active-prefix))

(test-assert "suffix-object: the pending suffix"
  (let ((s (transient-suffix ':command 'aa ':key "a")))
    (parameterize ((pending-suffix-param s))
      (eq? (transient-suffix-object) s))))
(test-assert "suffix-object: the current suffix"
  (let ((s (transient-suffix ':command 'aa ':key "a")))
    (module-set! tranche3-module 'transient--current-suffix s)
    (eq? (transient-suffix-object) s)))
(module-set! tranche3-module 'transient--current-suffix #f)
(test-assert "suffix-object: found by command in the transient's suffix list"
  (let ((s1 (transient-suffix ':command 'aa ':key "a"))
        (s2 (transient-suffix ':command 'bb ':key "b")))
    (module-set! tranche3-module 'transient--suffixes (list s1 s2))
    (parameterize ((prefix-param (transient-prefix ':command 'pp))
                   (*this-command* 'bb))
      (let ((answer (eq? (transient-suffix-object) s2)))
        (module-set! tranche3-module 'transient--suffixes #f)
        answer))))
(module-set! tranche3-module 'transient--suffixes #f)
(test-equal "suffix-object: a non-command COMMAND signals Emacs's wrong-type-argument"
            "Wrong type argument: command, nope, command"
            (guard (e (#t (error-message-string e)))
              (transient-suffix-object 'nope)))
(test-eq "suffix-object: nil with no prefix and no this-command"
         #f
         (parameterize ((prefix-param #f) (*this-command* #f))
           (transient-suffix-object)))

;; The maps' stored commands are symbols, as `defvar-keymap' writes them
;; in Emacs; the values below are Emacs 31.1's.
(test-eq "base map: C-g"
         'transient-quit-one (lookup-key transient-base-map (kbd "C-g")))
(test-eq "base map: <next>"
         'transient-scroll-up (lookup-key transient-base-map (kbd "<next>")))
(test-eq "map: C-t"
         'transient-show (lookup-key transient-map (kbd "C-t")))
(test-eq "edit map: C-h"
         'transient-help (lookup-key transient-edit-map (kbd "C-h")))
(test-eq "sticky map: C-g"
         'transient-quit-seq (lookup-key transient-sticky-map (kbd "C-g")))
(test-eq "predicate map: <transient-suspend>"
         'transient--do-suspend
         (lookup-key transient-predicate-map (kbd "<transient-suspend>")))
(test-eq "predicate map: <transient-set>"
         'transient--do-call
         (lookup-key transient-predicate-map (kbd "<transient-set>")))
(test-eq "resume map: <remap> <quit-window>"
         'transient-resume
         (lookup-key transient-resume-mode-map (kbd "<remap> <quit-window>")))

;; `transient-common-commands' is parsed at load by its defcustom's
;; :initialize; `transient.el::2212' is the shape.
(define common-layout (transient--get-layout 'transient-common-commands))
(define common-group (car (vector-ref common-layout 2)))
(test-eq "common layout: version 2"
         2 (vector-ref common-layout 0))
(test-eq "common layout: the outer group's class"
         'transient-columns (vector-ref common-group 0))
(test-equal "common layout: its three columns"
            '(transient-column transient-column transient-column)
            (map (lambda (k) (vector-ref k 0))
                 (vector-ref common-group 2)))
(test-equal "common layout: their child counts"
            '(5 3 3)
            (map (lambda (k) (length (vector-ref k 2)))
                 (vector-ref common-group 2)))
(define common-value-kids
  (vector-ref (car (vector-ref common-group 2)) 2))
(test-equal "common layout: the value commands' keys"
            '("C-x s  " "C-x C-s" "C-x C-k" "C-x p  " "C-x n  ")
            (map (lambda (s) (plist-get (cdr s) ':key))
                 common-value-kids))
(define common-hide (plist-get (vector-ref common-group 1) ':hide))
(test-assert "common layout: :hide is a function"
             (procedure? common-hide))
(test-eq "common layout: :hide answers t with nothing shown"
         #t (common-hide))

;; Changing the option re-initializes the layout, which is what its
;; :set and :initialize are for.
(customize-set-variable 'transient-common-command-prefix "C-c")
(define common-layout-c
  (transient--get-layout 'transient-common-commands))
(test-equal "common prefix C-c: the value commands' keys follow"
            '("C-c s  " "C-c C-s" "C-c C-k" "C-c p  " "C-c n  ")
            (map (lambda (s) (plist-get (cdr s) ':key))
                 (vector-ref (car (vector-ref
                                   (car (vector-ref common-layout-c 2)) 2))
                             2)))
(customize-set-variable 'transient-common-command-prefix "C-x")

;; `transient--make-transient-map'; the navigation default (`verbose')
;; wraps the parent in a composed keymap, so the lookups - not the
;; parent's identity - are what is asked.
(module-set! tranche3-module 'transient--suffixes #f)
(module-set! tranche3-module 'transient--editp #f)
(test-eq "make-transient-map: a binding inherited from `transient-map'"
         'transient-quit-one
         (lookup-key (make-transient-map) (kbd "C-g")))
(module-set! tranche3-module 'transient--editp #t)
(test-eq "make-transient-map: edit mode binds C-x l"
         'transient-set-level
         (lookup-key (make-transient-map) (kbd "C-x l")))
(module-set! tranche3-module 'transient--editp #f)
(test-eq "make-transient-map: an unbound key"
         #f
         (lookup-key (make-transient-map) (kbd "M-x")))

(test-end "schemacs_transient_tranche3")

;; ---------------------------------------------------------------
;; Tranche 4: Setup, Flow-Control and Pre-Commands
;; (`transient.el:2510'-`:3441'). The sections after it - Value,
;; Scope, Display - are still to be ported, so what is tested here is
;; the machinery that does not call into them: the suffix predicates,
;; levels, pre-command resolution, the generated key tests, class
;; predicates and the quit kludge.
;;---------------------------------------------------------------
(define tranche4-module (resolve-module '(schemacs transient)))
(define do-suffix-p (@@ (schemacs transient) transient--do-suffix-p))
(define use-level-p (@@ (schemacs transient) transient--use-level-p))
(define use-suffix-p (@@ (schemacs transient) transient--use-suffix-p))
(define inapt-suffix-p (@@ (schemacs transient) transient--inapt-suffix-p))
(define suffix-predicate (@@ (schemacs transient) transient--suffix-predicate))
(define get-pre-command (@@ (schemacs transient) transient--get-pre-command))
(define resolve-pre-command
  (@@ (schemacs transient) transient--resolve-pre-command))
(define init-suffix-key (@@ (schemacs transient) transient--init-suffix-key))
(define quit-kludge (@@ (schemacs transient) transient--quit-kludge))
(define setup-children (@@ (schemacs transient) transient-setup-children))

(define (tt-true-p) #t)
(define (tt-false-p) #f)
(put 'tt-true-p 'transient--function tt-true-p)
(put 'tt-false-p 'transient--function tt-false-p)
(define tt-opt-value 5)
;; A `define-custom` reader takes the symbol and ignores it.
(put 'tt-opt 'custom-reader (lambda (symbol) tt-opt-value))
(put 'tt-not-set 'custom-reader (lambda (symbol) #f))

(test-begin "schemacs_transient_tranche4")

(test-equal "a bare :if function symbol is called through its binding"
  '(#t #f)
  (list (do-suffix-p 'tt-true-p #f #f #f #f #f #f #f #t)
        (do-suffix-p 'tt-false-p #f #f #f #f #f #f #f #t)))
(test-equal "a lambda :if is already a procedure"
  '(#t #f)
  (list (do-suffix-p (lambda () #t) #f #f #f #f #f #f #f #t)
        (do-suffix-p (lambda () #f) #f #f #f #f #f #f #f #t)))
(test-equal ":if-not negates"
  '(#f #t)
  (list (do-suffix-p #f 'tt-true-p #f #f #f #f #f #f #t)
        (do-suffix-p #f 'tt-false-p #f #f #f #f #f #f #t)))
(test-equal ":if-non-nil and :if-nil read the variable"
  '(#t #f #t)
  (list (do-suffix-p #f #f #f 'tt-opt #f #f #f #f #t)
        (do-suffix-p #f #f 'tt-opt #f #f #f #f #f #t)
        (do-suffix-p #f #f 'tt-not-set #f #f #f #f #f #t)))
(test-equal ":if-mode matches major-mode, a symbol or a list"
  '(#t #t #t #t)
  (let ((buffer (allocate-buffer)))
    (set-buffer-local-value! buffer 'major-mode 'tt-child-mode)
    (with-current-buffer buffer
      (list (do-suffix-p #f #f #f #f 'tt-child-mode #f #f #f #t)
            (do-suffix-p #f #f #f #f '(tt-other-mode tt-child-mode)
                         #f #f #f #t)
            (do-suffix-p #f #f #f #f 'tt-child-mode 'tt-child-mode #f #f #t)
            (do-suffix-p #f #f #f #f #f 'tt-other-mode #f #f #t)))))
(put 'tt-child-mode 'derived-mode-parent 'tt-parent-mode)
(test-equal ":if-derived walks the mode's parentage"
  '(#t #f #f)
  (let ((buffer (allocate-buffer)))
    (set-buffer-local-value! buffer 'major-mode 'tt-child-mode)
    (with-current-buffer buffer
      (list (do-suffix-p #f #f #f #f #f #f 'tt-parent-mode #f #t)
            (do-suffix-p #f #f #f #f #f #f 'tt-other-mode #f #t)
            (do-suffix-p #f #f #f #f #f #f #f 'tt-parent-mode #t)))))

(test-equal "the level test reads the prefix's level"
  '(#t #t #f #f)
  (parameterize ((prefix-param (transient-prefix ':command 'tt ':level 4)))
    (list (use-level-p 1) (use-level-p 4) (use-level-p 5) (use-level-p 0))))
(test-equal "edit mode shows every level, all-levels shows everything"
  '(#t #t #t #t)
  (parameterize ((prefix-param (transient-prefix ':command 'tt ':level 2)))
    (let ((old-edit (@@ (schemacs transient) transient--editp))
          (old-all (@@ (schemacs transient) transient--all-levels-p)))
      (dynamic-wind
       (lambda () #f)
       (lambda ()
         (module-set! tranche4-module 'transient--editp #t)
         (let ((a (use-level-p 9)))
           (module-set! tranche4-module 'transient--all-levels-p #t)
           (list a (use-level-p 9) (use-level-p 9 #t)
                 (begin (module-set! tranche4-module 'transient--editp #f)
                        (use-level-p 9)))))
       (lambda ()
         (module-set! tranche4-module 'transient--editp old-edit)
         (module-set! tranche4-module 'transient--all-levels-p old-all))))))

(test-equal "a suffix's :if reaches its object"
  '(#t #f)
  (let ((on (transient-suffix ':key "a" ':command 'tt-true-p
                              ':if 'tt-true-p))
        (off (transient-suffix ':key "b" ':command 'tt-false-p
                               ':if 'tt-false-p)))
    (list (use-suffix-p on) (use-suffix-p off))))
(test-equal ":inapt-if marks a suffix inapt"
  '(#t #f)
  (let ((on (transient-suffix ':key "a" ':command 'tt
                              ':inapt-if 'tt-true-p))
        (off (transient-suffix ':key "b" ':command 'tt
                               ':inapt-if 'tt-false-p)))
    (list (inapt-suffix-p on) (inapt-suffix-p off))))
(test-equal "a nil predicate value is no predicate"
  #f
  (suffix-predicate (list 'transient-suffix ':key "x" ':if #f)))
(test-equal "the predicate and its value are answered together"
  '(:if tt-true-p)
  (suffix-predicate (list 'transient-suffix ':key "x" ':if 'tt-true-p)))

(test-equal "booleans and the short spellings resolve to pre-commands"
  (list 'transient--do-stay 'transient--do-warn 'transient--do-stay
        "bogus" 'transient--do-call 'transient--do-exit)
  (list (resolve-pre-command #t #t)
        (resolve-pre-command #f #t)
        (resolve-pre-command "stay" #t)
        (resolve-pre-command "bogus" #t)
        (resolve-pre-command 'transient--do-call #t)
        (let ((old (@@ (schemacs transient) transient--stack)))
          (dynamic-wind
           (lambda () #f)
           (lambda ()
             (module-set! tranche4-module 'transient--stack #f)
             (resolve-pre-command 'transient--do-return #t #t))
           (lambda ()
             (module-set! tranche4-module 'transient--stack old))))))

(define-command (tt-pre-command-target uarg)
  "A command for the pre-command lookup."
  (interactive "p")
  #t)

(test-equal "the predicate map is looked up by the command's name"
  '(transient--do-stay transient--do-stay)
  (let ((old (@@ (schemacs transient) transient--predicate-map))
        (map (make-sparse-keymap)))
    (define-key map (vector 'tt-pre-command-target) 'transient--do-stay)
    (module-set! tranche4-module 'transient--predicate-map map)
    (let ((answer (list (get-pre-command tt-pre-command-target)
                        (get-pre-command tt-pre-command-target #f
                                         'suffix))))
      (module-set! tranche4-module 'transient--predicate-map old)
      answer)))

(test-equal "a suffix without a key is an error"
  #t
  (guard (e (#t #t))
    (init-suffix-key (transient-suffix))
    #f))
(test-equal "an argument derives its shortarg and key, as Emacs does"
  '("-f" "-f" "x")
  (let ((derived (transient-option ':argument "-f"))
        (given (transient-option ':argument "-f" ':key "x")))
    (init-suffix-key derived)
    (init-suffix-key given)
    (list (oref derived shortarg) (oref derived key) (oref given key))))

(test-equal "setup-children uses the slot's function when it has one"
  '(0 1 2)
  (setup-children
   (transient-column ':setup-children (lambda (children) (cons 0 children)))
   '(1 2)))
(test-equal "and answers the children unchanged when it has none"
  '(1 2)
  (setup-children (transient-column) '(1 2)))

(test-equal "the quit kludge pushes C-g for the first quit"
  '(7)
  (let ((old command-error-function))
    (dynamic-wind
     (lambda () (quit-kludge 'enable))
     (lambda ()
       (parameterize ((*unread-command-events* '()))
         (command-error-function (list 'quit) "" #f)
         (*unread-command-events*)))
     (lambda ()
       (quit-kludge 'disable)
       (set! command-error-function old)))))
(test-equal "and disables back to the default error function"
  #t
  (let ((old command-error-function))
    (dynamic-wind
     (lambda () (quit-kludge 'enable))
     (lambda ()
       (quit-kludge 'disable)
       (eq? command-error-function command-error-default-function))
     (lambda () (set! command-error-function old)))))

(test-end "schemacs_transient_tranche4")

(test-begin "schemacs_transient_commands")

;; -------------------------------------------------------------------------------------------------
;; An Emacs lambda list's `&optional' and `&rest'

(transient-define-suffix trans-test-optional (&optional a (b 10) &rest r)
  "A suffix with an Emacs lambda list."
  :transient #t
  (interactive (list nil))
  (list a b r))

(test-equal "a suffix with only optionals called with no arguments"
            '(#f 10 ())
            (trans-test-optional))
(test-equal "its first optional takes the first argument"
            '(1 10 ())
            (trans-test-optional 1))
(test-equal "an overridden default and a rest list"
            '(1 2 (3 4))
            (trans-test-optional 1 2 3 4))
(test-equal "the last argument list slot is the suffix's own"
            '(1 2 (3 4 5))
            (trans-test-optional 1 2 3 4 5))

;; -------------------------------------------------------------------------------------------------
;; The suffix objects of the commands defined in transient.scm itself

(test-assert "transient-describe has a suffix object"
             (eieio-object-p (get 'transient-describe 'transient--suffix)))
;; `eieio-object-class' answers the class name symbol here (see
;; eieio.scm: the GOOPS class object prints as the name in Emacs, and
;; magit compares and prints the name).
(test-assert "of its own class"
             (eq? (eieio-object-class
                   (get 'transient-describe 'transient--suffix))
                  'transient-describe-target))
(test-assert "transient-preset has a preset-class suffix object"
             (eq? (eieio-object-class
                   (get 'transient-preset 'transient--suffix))
                  'transient-value-preset))
(test-assert "a plain suffix command's object is a transient-suffix"
             (eq? (eieio-object-class
                   (get 'transient-toggle-common 'transient--suffix))
                  'transient-suffix))
(test-equal "transient-toggle-common is transient"
            #t
            (oref (get 'transient-toggle-common 'transient--suffix)
                  transient))
(test-equal "transient-echo-arguments carries its key"
            "x"
            (oref (get 'transient-echo-arguments 'transient--suffix)
                  key))
(test-equal "and its description"
            "Echo arguments"
            (oref (get 'transient-echo-arguments 'transient--suffix)
                  description))
(test-assert "transient-toggle-level-limit's description is computed"
             (procedure?
              (oref (get 'transient-toggle-level-limit 'transient--suffix)
                    description)))
(test-assert "a suffix object names its command"
             (eq? 'transient-toggle-docstrings
                  (oref (get 'transient-toggle-docstrings
                             'transient--suffix)
                        command)))

;; -------------------------------------------------------------------------------------------------
;; The no-op command and the state toggles

(test-equal "transient-noop does nothing and answers nil"
            #f
            (transient-noop))

(set! transient--showp #f)
(test-equal "transient-show asks for the menu buffer"
            #t
            (transient-show))
(test-equal "and sets the flag"
            #t
            transient--showp)
(set! transient--showp #f)

(set! transient--helpp #f)
(test-equal "transient-help called interactively turns help on"
            #t
            (transient-help #t))
(test-equal "and says so"
            #t
            transient--helpp)
(set! transient--helpp #f)

(set! transient--docsp #f)
(test-equal "transient-toggle-docstrings turns docstrings on"
            #t
            (transient-toggle-docstrings))
(test-equal "and off again"
            #f
            (transient-toggle-docstrings))
(test-equal "and permanently with an argument"
            'permanent
            (transient-toggle-docstrings #t))
(set! transient--docsp #f)

(let ((old (transient-show-common-commands)))
  (test-equal "transient-toggle-common flips the option"
              (not old)
              (transient-toggle-common))
  (test-equal "and flips it back"
              old
              (transient-toggle-common)))

(set! transient--all-levels-p #f)
(set! transient--refreshp #f)
(test-equal "transient-toggle-level-limit answers the new state"
            #t
            (transient-toggle-level-limit))
(test-equal "and asks for a refresh"
            #t
            transient--refreshp)
(test-equal "with the flag on"
            #t
            transient--all-levels-p)
(set! transient--all-levels-p #f)
(set! transient--refreshp #f)

(test-equal "transient-toggle-debug says what it did"
            "Debugging transient enabled"
            (parameterize ((*inhibit-message* #t))
              (set! transient--debug-enabled #f)
              (transient-toggle-debug)))
(test-equal "and toggles back off"
            "Debugging transient disabled"
            (parameterize ((*inhibit-message* #t))
              (transient-toggle-debug)))

(test-end "schemacs_transient_commands")

(test-begin "schemacs_transient_value")

;; -------------------------------------------------------------------------------------------------
;; Defaults

(test-equal "a prefix's default value is its `default-value' slot"
            42
            (transient-default-value
             (transient-prefix ':command 'p ':value 42)))
(test-equal "a prefix without one answers nil"
            #f
            (transient-default-value (transient-prefix ':command 'p)))
(test-assert "a suffix has no default value"
             (eq? eieio--unbound
                  (transient-default-value
                   (transient-option ':argument "--x"))))

;; -------------------------------------------------------------------------------------------------
;; Prompts

(test-equal "an option's prompt is its argument and a colon"
            "--foo: "
            (transient-prompt (transient-option ':argument "--foo")))
(test-equal "an argument ending in = is its own prompt"
            "--color="
            (transient-prompt (transient-option ':argument "--color=")))
(test-equal "a missing argument falls back to the bug prompt"
            "[BUG: no prompt]: "
            (transient-prompt (transient-switch)))
(test-equal "a prompt function is called with the object"
            "foo: "
            (transient-prompt
             (transient-option ':argument "--foo"
                               ':prompt (lambda (obj)
                                          (string-append
                                           (substring (oref obj argument) 2)
                                           ": ")))))

;; -------------------------------------------------------------------------------------------------
;; Values

(test-equal "an option's value concatenates its argument"
            "--foobar"
            (let ((obj (transient-option ':argument "--foo")))
              (oset obj value "bar")
              (transient-infix-value obj)))
(test-equal "a multi-value option answers a cons"
            '("--foo" . "bar")
            (let ((obj (transient-option ':argument "--foo"
                                         ':multi-value #t)))
              (oset obj value "bar")
              (transient-infix-value obj)))
(test-equal "a plain suffix has no value"
            #f
            (transient-infix-value (transient-suffix ':command 'x)))
(test-equal "wrapping a plain value is a one-element list"
            '("--foobar")
            (let ((obj (transient-option ':argument "--foo")))
              (oset obj value "bar")
              (transient--get-wrapped-value obj)))
(test-equal "wrapping a repeated value is the option-prefixed list"
            '("--fooa" "--foob")
            (let ((obj (transient-option ':argument "--foo"
                                         ':multi-value 'repeat)))
              (oset obj value '("a" "b"))
              (transient--get-wrapped-value obj)))

;; -------------------------------------------------------------------------------------------------
;; Setting

(let ((obj (transient-option ':argument "--foo"))
      (pfx (transient-prefix ':command 'p ':incompatible '())))
  ;; The `:after' behaviour reads the active prefix (Emacs's method
  ;; would signal on a nil prefix too).
  (parameterize ((*transient--prefix* pfx))
    (transient-infix-set obj "v"))
  (test-equal "setting an infix stores its value"
              "v"
              (oref obj value)))
(let ((pfx (transient-prefix ':command 'p ':incompatible '())))
  (parameterize ((*transient--prefix* pfx))
    (test-equal "a second option is left alone with no incompatibilities"
                "v"
                (let ((obj (transient-option ':argument "--bar")))
                  (transient-infix-set obj "v")
                  (oref obj value))))
  (test-equal "setting the active prefix's value answers the refresh symbol"
              'updated-value
              (parameterize ((*transient--prefix* pfx))
                (transient-prefix-set "new")))
  (test-equal "and stores it"
              "new"
              (oref pfx value)))

;; -------------------------------------------------------------------------------------------------
;; Argument values and extraction

(test-equal "an option's value in an argument list"
            "red"
            (transient-arg-value "--color=" '("--color=red")))
(test-equal "an option that is not there"
            #f
            (transient-arg-value "--color=" '("--debug")))
(test-equal "a switch is true when present"
            #t
            (transient-arg-value "--debug" '("--debug")))
;; Emacs's nil ARGS is `#f` in this tree; `(member x nil)` is nil there,
;; and `member` on `#f` raises here. `magit-commit-assert`'s `--all`
;; guard is the caller that found it with nothing staged.
(test-equal "a nil argument list is Emacs's nil, not an error"
            '(#f #f)
            (list (transient-arg-value "--debug" #f)
                  (transient-arg-value "--color=" #f)))
(test-equal "extraction strips the argument prefix"
            "yz"
            ((transient--extract-value
              (transient-option ':argument "--x")) "--xyz"))
(test-equal "extraction by regexp takes group one"
            "curlybar"
            ((transient--extract-value
              (transient-switches
               ':argument-regexp "\\`--\\([a-z]+\\)"))
             "--curlybar"))

;; -------------------------------------------------------------------------------------------------
;; The remember-value gate

(test-equal "an event not named by remember-value does nothing"
            #f
            (let ((pfx (transient-prefix ':command 'p
                                         ':remember-value '(exit))))
              (parameterize ((*transient--prefix* pfx)
                             (*this-command* 'some-command))
                (transient--maybe-set-value 'quit))))

(test-equal "transient-args rejects a non-prefix"
            "Not a transient prefix: nope"
            (guard (e (else (error-message-string e)))
              (transient-args 'nope)))

(test-end "schemacs_transient_value")

(test-begin "schemacs_transient_return_scope_history")

(test-equal "a prefix's history key defaults to its command"
            'p
            (transient--history-key (transient-prefix ':command 'p)))
(test-equal "an explicit history key wins"
            'h
            (transient--history-key
             (transient-prefix ':command 'p ':history-key 'h)))

(let ((saved transient-history))
  (dynamic-wind
   (lambda () (set! transient-history '()))
   (lambda ()
     (let ((obj (transient-prefix ':command 'p)))
       (transient--history-push obj "a")
       (transient--history-push obj "b")
       (transient--history-push obj "a")
       (test-equal "history-push keeps the newest first and unique"
                   '((p "a" "b"))
                   transient-history))
     (let ((obj (transient-prefix ':command 'q)))
       (transient--history-init obj)
       (test-equal "history-init leaves the transient-history alist alone"
                   '((p "a" "b"))
                   transient-history)
       (test-equal "and stores it in the object's history slot"
                   '(())
                   (oref obj history))))
   (lambda () (set! transient-history saved))))

(test-equal "scope with no active prefix is nil"
            #f
            (transient-scope))
(test-equal "init-return does nothing without a transient stack"
            #f
            (let ((obj (transient-prefix ':command 'p)))
              (transient-init-return obj)
              (oref obj return)))

(test-end "schemacs_transient_return_scope_history")

;;----------------------------------------------------------------------
;; Format (`transient.el:4612')
;;----------------------------------------------------------------------
;;
;; The dispatch these exercise is Emacs `cl-generic''s: `transient-format'
;; has primaries for a string, an integer and `null' (both of this tree's
;; nils), and the suffix's `:around' adds the edit-mode level and the
;; button. The expected strings are Emacs's renderings; the button is off
;; (via `transient-enable-menu-navigation' = nil) wherever the text is
;; compared, because a text button's string is the same string with the
;; `button' properties a display would use.
;;----------------------------------------------------------------------
(test-begin "schemacs_editor_transient_format")

(test-equal "a string is formatted as a heading"
  (list "hello" 'transient-heading)
  (let ((s (transient-format "hello")))
    (list s (get-text-property 0 'face s))))
(test-equal "an integer is formatted as its character"
  "A"
  (transient-format 65))
(test-equal "nil is a newline, for both of this tree's nils"
  '("\n" "\n")
  (list (transient-format #f) (transient-format '())))

(define (test-fmt-prefix)
  (transient-prefix ':command 'fmt-demo ':level 1))

(define (test-fmt-infix)
  ;; `transient-infix' is abstract (third-party subclasses implement
  ;; its methods); `transient-switch' is a concrete infix, which is what
  ;; a real menu holds.
  (transient-switch ':command 'fmt-foo ':key "k"
                    ':description "desc" ':format " %k %d"
                    ':argument "-f"))

(test-equal "an infix's format substitutes its key and description"
  '(" k desc" "desc" "k")
  (parameterize ((*transient--prefix* (test-fmt-prefix))
                 (*transient--pending-group* (transient-row ':level 1))
                 (transient-enable-menu-navigation #f))
    (let ((obj (test-fmt-infix)))
      (list (transient-format obj)
            (transient-format-description obj)
            (substring-no-properties (transient-format-key obj))))))

(test-equal "a row lays its suffixes out with a three-space separator"
  " k desc   \n"
  (parameterize ((*transient--prefix* (test-fmt-prefix))
                 (*transient--pending-group* (transient-row ':level 1))
                 (transient-enable-menu-navigation #f))
    (with-temp-buffer
      (transient--insert-group
       (transient-row ':level 1 ':suffixes (list (test-fmt-infix))))
      (buffer-string))))

(test-equal "column stops are the widths plus a two-column gap"
  '(0 4 10)
  (parameterize ((*transient--prefix*
                  (transient-prefix ':command 'fmt-demo ':level 1
                                    ':column-widths #f))
                 (transient-align-variable-pitch #f))
    (transient--column-stops (list (list "ab") (list "cdef")))))

(test-equal "align-to pads with spaces up to the stop"
  "ab   "
  (parameterize ((*transient--prefix* (test-fmt-prefix))
                 (transient-align-variable-pitch #f))
    (with-temp-buffer
      (insert "ab")
      (transient--align-to 5)
      (buffer-string))))

(test-equal "mapn continues past the shortest list with nil"
  '((1 a) (2 #f) (3 #f))
  (transient--mapn list '(1 2 3) '(a)))

(test-equal "seq-reductions-from includes the initial value"
  '(0 3 5)
  (transient--seq-reductions-from + '(3 2) 0))

(test-equal "get-summary prefers the summary slot, then the command's docstring"
  '("sum" "Write the buffer back to its file")
  (parameterize ((*transient--prefix* (test-fmt-prefix))
                 (transient-enable-menu-navigation #f))
    (list (transient-get-summary
           (transient-switch ':command 'save-buffer ':key "s"
                             ':description "save" ':argument "-f"
                             ':summary "sum"))
          (transient-get-summary
           (transient-switch ':command 'save-buffer ':key "s"
                             ':description "save" ':argument "-f")))))

(test-end "schemacs_editor_transient_format")

;; ---------------------------------------------------------------------
;; Help, Menu Navigation and Compatibility (`transient.el:5167'-`:5737')

(test-begin "schemacs_editor_transient_help")

(test-equal "a prefix's show-help slot is called with the prefix object"
  '(#t)
  (let* ((got #f)
         (obj (transient-prefix
               ':command 'fmt-demo
               ':show-help (lambda (o) (set! got o)))))
    (transient-show-help obj)
    (list (eq? got obj))))

(test-assert "an info-manual target signals naming the unported Info viewer"
  (guard (e (#t (string-contains (error-message-string e)
                                 "Info is not ported")))
    (transient-show-help
     (transient-prefix ':command 'fmt-demo ':info-manual "(emacs)"))
    #f))

(test-assert "a man-page target signals naming the unported man viewer"
  (guard (e (#t (string-contains (error-message-string e)
                                 "viewer is not ported")))
    (transient-show-help
     (transient-prefix ':command 'fmt-demo ':man-page "git"))
    #f))

;; Emacs 31.1's own answers for the same fixture (`emacs -Q --batch`).
(test-equal "goto-argument-description finds each option's description"
  '(8 12 25 53)
  (with-temp-buffer
    (insert "       -a, --all\n       --gpg-sign[=<keyid>]\n       --\n")
    (map (lambda (arg)
           (goto-char (point-min))
           (transient--goto-argument-description arg)
           (point))
         '("-a" "--all" "--gpg-sign=" "--"))))

(test-equal "rebind-quit moves q and Q along and leaves the rest"
  '("Q" "M-q" "x")
  (map (lambda (k)
         (transient-rebind-quit-commands
          (transient-switch ':command 'fmt-demo ':key k
                            ':description "d" ':argument "-f")))
       '("q" "Q" "x")))

(test-equal "bind-q-to-quit binds q in the base and sticky maps"
  (list transient-quit-one transient-quit-seq)
  (begin
    (transient-bind-q-to-quit)
    (list (lookup-key transient-base-map (kbd "q"))
          (lookup-key transient-sticky-map (kbd "q")))))

(test-assert "bind-q-to-quit installs the rebinding function"
  (begin
    (transient-bind-q-to-quit)
    (eq? (transient-substitute-key-function)
         transient-rebind-quit-commands)))

(test-equal "edebug and the two suspensions are false without their systems"
  '(#f #f #f)
  (list (transient--edebug-command-p)
        (transient--suspend-text-conversion-style)
        (transient--suspend-which-key-mode)))

;; Emacs 31.1's own `transient-font-lock-keywords': the regexp is
;; `regexp-opt`'s output for the five form names, which this tree's
;; `regexp-opt` produces byte for byte.
(test-equal "font-lock keywords are Emacs's regexp and two face specs"
  (list
   "(\\(transient-define-\\(?:argument\\|group\\|\\(?:in\\|pre\\|suf\\)fix\\)\\)\\_>[ \t'(]*\\(\\(?:\\sw\\|\\s_\\)+\\)?"
   (list (list 1 'font-lock-keyword-face)
         (list 2 'font-lock-function-name-face #f #t)))
  (list (car (car transient-font-lock-keywords))
        (cdr (car transient-font-lock-keywords))))

(test-equal "a cons-option answers argument.value and derives its description"
  (list (cons ':foo "bar") "foo" "bar" #f "--foo")
  (let ((o (transient-cons-option ':command 'fmt-demo ':key "k"
                                  ':argument ':foo)))
    (oset o value "bar")
    (list (transient-infix-value o)
          (transient-format-description o)
          (substring-no-properties (transient-format-value o))
          (transient-infix-value
           (transient-cons-option ':command 'fmt-demo ':key "k"
                                  ':argument "--foo"))
          (transient-format-description
           (transient-cons-option ':command 'fmt-demo ':key "k"
                                  ':argument "--foo")))))

(test-equal "a lisp-variable infix reads, describes, prompts and writes its variable"
  '("val" "test-ly" "Set test-ly: " "new")
  (with-temp-buffer
    (set-buffer-local-value! (current-buffer) 'test-ly "val")
    (let ((o (transient-lisp-variable ':command 'fmt-demo ':key "k"
                                      ':variable 'test-ly)))
      (transient-init-value o)
      (list (oref o value)
            (transient-format-description o)
            (transient-prompt o)
            (begin (transient-infix-set o "new")
                   (buffer-local-value (current-buffer) 'test-ly))))))

(test-end "schemacs_editor_transient_help")

;;------------------------------------------------------------------
;; Prefix setup, and three reads that used to apply a list
;;
;; Each of these is a bug the Magit menus found: the prefix's state
;; variable was assigned by *applying* the setter's old value; the
;; minor-mode fallback called `(*minor-mode-list*)' and applied the
;; list; and `transient--maybe-set-value' sent the nil `remember-value'
;; to the variable reader.
;;------------------------------------------------------------------

(transient-define-prefix t-test-prefix ()
  "Test prefix for `transient--init-objects'."
  #("Do"
    ("n " transient-noop))
  (interactive))

(test-begin "schemacs_editor_transient_setup")

(test-equal "transient--init-objects sets the prefix without applying it"
  '(#t #t)
  (let ((init (@@ (schemacs transient) transient--init-transient))
        (get-pre (@@ (schemacs transient) transient--get-pre-command)))
    (init 't-test-prefix #f '())
    (let ((ok (eq? (oref (*transient--prefix*) command) 't-test-prefix))
          (pre (get-pre 'transient-noop #f)))
      (*transient--prefix* #f)
      (list ok (and (symbol? pre) #t)))))

(test-equal "the minor-mode variable fallback reads the list, not applies it"
  #f
  ((@@ (schemacs transient) transient--symbol-value) 'overwrite-mode))

(test-equal "a nil remember-value exits without reading `#f' as a variable"
  (list #f 'no-error)
  (let ((init-objects (@@ (schemacs transient) transient--init-objects)))
    (init-objects 't-test-prefix #f '())
    (let ((answer (guard (ex (else 'no-error))
                    (transient--maybe-set-value 'exit))))
      (*transient--prefix* #f)
      (list answer 'no-error))))

(test-end "schemacs_editor_transient_setup")

;; The font-lock registration (`transient.el:5646'): with the MODE arm of
;; `font-lock-add-keywords' ported, the keywords are registered for
;; `emacs-lisp-mode' as Emacs registers them.
(test-begin "schemacs_editor_transient_font_lock")
(test-assert "transient-font-lock-keywords is registered for emacs-lisp-mode"
  (let ((cell (assq 'emacs-lisp-mode font-lock-keywords-alist)))
    (and cell
         (member transient-font-lock-keywords (map car (cdr cell)))
         #t)))
(test-end "schemacs_editor_transient_font_lock")
