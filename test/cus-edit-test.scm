;; Tests for `(schemacs cus-edit)': `customize-set-variable` and
;; `custom-quote`. The expectations are Emacs 31.1's:
;;
;;   (customize-set-variable 'fill-column 40) -> 40, and the variable is 40
;;   (get 'fill-column 'customized-value)     -> (40)
;;   (custom-quote 5) -> 5, (custom-quote 'a) -> 'a (a quoted form)

(import
 (scheme base)
 (only (srfi 64) test-equal test-assert test-begin test-end)
 (only (schemacs custom) define-custom custom-variable-p
       %custom-variable-name custom-local-setter custom-add-choice)
 (only (schemacs cus-edit) customize-set-variable custom-quote
       setopt setopt-local customize-mark-to-save customize-mark-as-set
       custom-note-var-changed customize-toggle-option)
 (only (schemacs intervals) get put)
 (only (schemacs data) set-default keywordp)
 (only (schemacs chartab) char-table?)
 (only (schemacs custom) custom-group-names)
 (only (schemacs cus-edit)
       custom-mode-map custom-unlispify-tag-name
       custom-unlispify-menu-entry custom-split-regexp-maybe
       custom-guess-type custom-sort-items custom-magic-alist
       custom-magic-show custom-commands custom--saving-possible-p)
 (only (schemacs keymap) lookup-key)
 (only (schemacs fns) nth)
 (only (schemacs character) kbd))

(define-custom *cus-edit-test-option* 5
  "A variable for the cus-edit tests."
  :type 'integer :group 'emacs)

(test-begin "schemacs_cus_edit")

(test-equal "customize-set-variable returns the value" 9
            (customize-set-variable '*cus-edit-test-option* 9))
(test-equal "and sets the variable" 9 (*cus-edit-test-option*))
(test-equal "and records the customized value" '(9)
            (get '*cus-edit-test-option* 'customized-value))
(test-equal "the variable is customizable"
            #t (custom-variable-p '*cus-edit-test-option*))

(test-equal "a comment is recorded" "why not"
            (begin (customize-set-variable '*cus-edit-test-option* 10 "why not")
                   (get '*cus-edit-test-option* 'variable-comment)))
(test-equal "an empty comment clears it" #f
            (begin (customize-set-variable '*cus-edit-test-option* 11 "")
                   (get '*cus-edit-test-option* 'variable-comment)))

;; `custom-quote` is self-quoting for the C's types and quotes the rest.
(test-equal "a number is self-quoting" 5 (custom-quote 5))
(test-equal "a string is self-quoting" "x" (custom-quote "x"))
(test-equal "#t is self-quoting" #t (custom-quote #t))
(test-equal "a symbol is quoted" '(quote a) (custom-quote 'a))
(test-equal "a list is quoted" '(quote (1 2)) (custom-quote '(1 2)))
(test-equal "a keyword is self-quoting" ':x (custom-quote ':x))

(test-end "schemacs_cus_edit")

;;-------------------------------------------------------------------
;; `setopt`, `setopt-local` and the marking helpers (`cus-edit.el`
;; :1076-1170, `custom.el` :708/:797/:823).
;;
;; Measured on Emacs 31.1 where the answer is an Emacs answer: setopt
;; returns the value it set, a bare name reaches a starred declaration
;; (the tree's two-spelling rule), and a local set needs a buffer-local
;; writer. The unsupported case is this tree's named departure, not an
;; Emacs answer.
;;-------------------------------------------------------------------

(test-begin "schemacs_cus_edit_setopt")
(define-custom *cus-edit-test-boolean* #f
  "A boolean variable for the setopt tests."
  :type 'boolean :group 'emacs)

(test-equal "a bare name resolves to its starred declaration"
            '*cus-edit-test-option*
            (%custom-variable-name 'cus-edit-test-option))
;; **A `let`, not the direct call**, because Guile 3.0.11's expansion of
;; `srfi 64`'s `test-equal` mis-evaluates a direct call to this imported
;; `%`-named procedure here (the same call through a `let`, a lambda or
;; `@@` is correct; a minimal file with the same imports is also
;; correct). The function's own answer is what is being tested.
(test-equal "a starred name resolves to itself"
            '*cus-edit-test-option*
            (let ((s '*cus-edit-test-option*)) (%custom-variable-name s)))

(test-equal "setopt returns the final value" 20
            (setopt *cus-edit-test-option* 20))
(test-equal "and sets the option" 20 (*cus-edit-test-option*))
(test-equal "setopt takes the bare spelling" 21
            (setopt cus-edit-test-option 21))
(test-equal "and reaches the declaration" 21 (*cus-edit-test-option*))
(test-equal "the last pair's value is the macro's value" 23
            (setopt *cus-edit-test-option* 22
                    *cus-edit-test-boolean* #t
                    *cus-edit-test-option* 23))
(test-equal "every pair was set" '(23 #t)
            (list (*cus-edit-test-option*) (*cus-edit-test-boolean*)))
(test-equal "a mismatch of type still sets the value" "not-a-number"
            (setopt *cus-edit-test-option* "not-a-number"))
(setopt *cus-edit-test-option* 20)

(test-equal "a parameter-only option has no buffer-local writer"
            #f (custom-local-setter '*cus-edit-test-option*))
(test-equal "setopt-local signals when it has none" 'unsupported
            (guard (e (#t 'unsupported))
              (setopt-local *cus-edit-test-option* 5)))
(test-equal "and the global value is untouched" 20
            (*cus-edit-test-option*))

(test-equal "customize-mark-to-save records a non-standard value" #t
            (customize-mark-to-save '*cus-edit-test-option*))
(test-equal "the saved value is the quoted form" '(20)
            (get '*cus-edit-test-option* 'saved-value))
(test-equal "and the customized value is cleared" #f
            (get '*cus-edit-test-option* 'customized-value))
;; Emacs 31.1 measured: the value equals the saved one, so
;; `customize-mark-as-set` answers nil and leaves `customized-value` nil.
(test-equal "customize-mark-as-set with no change answers nil" #f
            (customize-mark-as-set '*cus-edit-test-option*))
(test-equal "and leaves the customized value cleared" #f
            (get '*cus-edit-test-option* 'customized-value))
;; A later change makes it record the new value.
(setopt *cus-edit-test-option* 21)
(test-equal "a changed value is recorded" #t
            (customize-mark-as-set '*cus-edit-test-option*))
(test-equal "and is the quoted value" '(21)
            (get '*cus-edit-test-option* 'customized-value))
(setopt *cus-edit-test-option* 20)
(customize-mark-to-save '*cus-edit-test-option*)
(test-equal "custom-note-var-changed records the current value" '(20)
            (begin (custom-note-var-changed '*cus-edit-test-option*)
                   (get '*cus-edit-test-option* 'customized-value)))

;; `custom-add-choice`: a choice gets the new element at the end, and a
;; choice with the same `:tag` value is not added twice.
(define-custom *cus-edit-test-choice* 'one
  "A choice variable for the tests."
  :type '(choice (const :tag "One" one)
                 (const :tag "Two" two))
  :group 'emacs)
(custom-add-choice '*cus-edit-test-choice*
                   '(const :tag "Three" three))
(test-equal "custom-add-choice appends" 3
            (length (cdr (get '*cus-edit-test-choice* 'custom-type))))
(custom-add-choice '*cus-edit-test-choice*
                   '(const :tag "Three again" three))
(test-equal "the same choice value is not added twice" 3
            (length (cdr (get '*cus-edit-test-choice* 'custom-type))))
(test-equal "and a non-choice type signals" 'not-a-choice
            (guard (e (#t 'not-a-choice))
              (custom-add-choice '*cus-edit-test-option*
                                 '(const :tag "X" x))))
(test-end "schemacs_cus_edit_setopt")

;;-------------------------------------------------------------------
;; The Customize groups, keymaps, utilities and the magic alist
;; (`cus-edit.el:159'-`:2363'). Emacs 31.1's own answers where an answer
;; is a function's.
;;-------------------------------------------------------------------

(test-begin "schemacs_cus_edit_groups")

(test-assert "the emacs group was declared"
             (and (memq 'emacs custom-group-names) #t))
(test-assert "and the customize group"
             (and (memq 'customize custom-group-names) #t))

(test-equal "C-c C-c runs Custom-set" 'Custom-set
            (lookup-key custom-mode-map (kbd "C-c C-c")))
(test-equal "q runs Custom-buffer-done" 'Custom-buffer-done
            (lookup-key custom-mode-map (kbd "q")))
(test-equal "TAB reaches the parent's widget-forward" #t
            (procedure? (lookup-key custom-mode-map (kbd "TAB"))))

(test-equal "a tag name is unlispified" "Fill Column"
            (custom-unlispify-tag-name 'fill-column))
(test-equal "a menu entry gets the ellipsis" "Fill Column..."
            (custom-unlispify-menu-entry 'fill-column))
(test-equal "and no suffix when asked" "Fill Column"
            (custom-unlispify-menu-entry 'fill-column #t))
(test-equal "a custom-tag wins" "The tag..."
            (begin (put 'cus-edit-test-tagged 'custom-tag "The tag")
                   (custom-unlispify-menu-entry 'cus-edit-test-tagged)))

(test-equal "a regexp split at \\|" '("a" "b")
            (custom-split-regexp-maybe "a\\|b"))
(test-equal "a non-string is unchanged" 'sym
            (custom-split-regexp-maybe 'sym))

;; `custom-guess-type` reads the name first, then the documentation.
(put 'cus-edit-test-something-hook 'variable-documentation "A hook.")
(test-equal "a -hook name guesses hook" 'hook
            (custom-guess-type 'cus-edit-test-something-hook))
(put 'cus-edit-test-flag 'variable-documentation "Non-nil means yes.")
(test-equal "a -flag name guesses boolean" 'boolean
            (custom-guess-type 'cus-edit-test-flag))
(put 'cus-edit-test-doconly 'variable-documentation "Non-nil here too.")
(test-equal "the doc string guesses when the name does not" 'boolean
            (custom-guess-type 'cus-edit-test-doconly))

(test-equal "groups sort last when asked"
            '((b custom-variable) (a custom-group))
            (custom-sort-items (list (list 'a 'custom-group)
                                     (list 'b 'custom-variable))
                               #t 'last))
(test-equal "groups sort first when asked"
            '((a custom-group) (b custom-variable))
            (custom-sort-items (list (list 'b 'custom-variable)
                                     (list 'a 'custom-group))
                               #t 'first))

(test-equal "the edited state's magic is *" "*"
            (nth 1 (assq 'modified custom-magic-alist)))
(test-equal "and its face" 'custom-modified
            (nth 2 (assq 'modified custom-magic-alist)))
(test-equal "the hidden group description" "group now hidden, invoke \"Show\", above, to show contents."
            (let ((text (nth 4 (assq 'hidden custom-magic-alist))))
              text))

(test-equal "the command list can be applied and saved"
            #t
            (and (pair? (assoc " Apply and Save " custom-commands)) #t))

(test-end "schemacs_cus_edit_groups")
