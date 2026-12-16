;; `menu-bar.el`'s standard menus, as far as this tree backs them.
;;
;; **A suite of its own, and a process of its own, because the library
;; has side effects**: loading `(schemacs menu-bar)` defines
;; `[menu-bar file]` and `[menu-bar edit]` in `global-map`, so every
;; test in the other suite that builds its own bar would see them too.
;; (`menu-bar-tests.scm` is `keyboard.c`'s half and must stay free of
;; them.)
;;
;; What is checked here is the part a click depends on: the bar reaches
;; the item, and the item's key sequence reaches its command - which is
;; `access_keymap`'s `get_keyelt` coercion, the thing that makes a mouse
;; click and a typed chord arrive at the same command.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) string-contains)
        (only (schemacs buffer) allocate-buffer *current-buffer*
              current-buffer with-current-buffer get-buffer-create
              buffer-read-only? text-editor-undo-list
              ;; The Options toggles' `:button` forms read it.
              transient-mark-mode-value set-buffer-local-value!)
        ;; The `:button` forms are data evaluated where the menu is
        ;; built; the names they read are imported here for the same
        ;; reason a mode's interactive expression imports its own.
        (only (schemacs data) default-value default-boundp set-default)
        (only (schemacs frame) *blink-cursor-mode* frame-parameter
              set-frame-parameter)
        (only (schemacs tool-bar) tool-bar-mode-variable)
        (only (schemacs scroll-bar) *scroll-bar-mode*)
        (only (schemacs fringe) fringe-mode-value)
        (only (schemacs command) command-record-named)
        ;; The Paste form asks the selection backend, as Emacs's does.
        (only (schemacs select) gui-backend-selection-exists-p)
        ;; The undo state the Undo/Redo `:enable` forms read.
        (only (schemacs simple) undo undo--last-change-was-undo-p
              *last-command* *pending-undo-list* *kill-ring*)
        ;; The debugger toggles' variables - `eval.c`'s.
        (only (schemacs eval) debug-on-error debug-on-quit)
        (only (guile) eval)
        (only (schemacs frame) *current-frame* new-frame)
        (only (schemacs editfns) insert buffer-string goto-char point)
        ;; The Search submenu's commands and the state its `:enable`
        ;; forms read (`menu-bar.el:265-406`, `isearch.el:253-270`).
        (only (schemacs menu-bar)
              menu-bar-search-menu
              nonincremental-search-forward nonincremental-search-backward
              nonincremental-re-search-forward nonincremental-re-search-backward
              nonincremental-repeat-search-forward
              nonincremental-repeat-search-backward
              menu-bar-last-search-type
              ;; The Incremental Search submenu and the Options menu's
              ;; Default Search Options (`menu-bar.el:331`, `:1484`).
              menu-bar-search-options-menu
              menu-bar-search-literal menu-bar-search-regexp
              menu-bar-search-words menu-bar-search-symbols
              toggle-case-fold-search toggle-debug-on-error toggle-debug-on-quit
              menu-bar-options-menu menu-bar-custom-menu
              menu-bar-project-menu menu-bar-project-item)
        (only (schemacs isearch) search-ring regexp-search-ring
              search-default-mode word-search-regexp isearch-symbol-regexp)
        (only (schemacs buffer) *case-fold-search*)
        (only (schemacs textprop) get-text-property)
        (only (schemacs help-fns)
              describe-function help-fns--insert-menu-bindings)
        (only (schemacs keymap) %keymap-lookup keymap-order
              keymap-bindings *default-keymap*)
        (only (guile) hashv-ref)
        (only (schemacs character) kbd)
        (only (schemacs keyboard) menu-bar-items *menu-bar-final-items*)
        (only (schemacs buffer) allocate-buffer get-buffer-create buffer-list
              set!buffer-name *buffer-list*)
        ;; Save Options' `customize-mark-to-save` and the Custom table
        ;; the Blink Cursor item is declared in.
        (only (schemacs custom) custom-variable-p)
        (only (schemacs cus-edit) customize-mark-to-save)
        (only (schemacs intervals) get put)
        (only (schemacs menu-bar)
              menu-bar-separator global-buffers-menu-map
              menu-bar-update-buffers frame-or-buffer-changed-p
              popup-menu menu-bar-describe-menu
              ;; The predicates the new `:button`/`:visible` forms read.
              menu-bar-frame-for-menubar menu-bar-positive-p))

(test-begin "schemacs_editor_menu_bar_menus")

(test-equal "the bar has the menus this tree can back, in display order"
  '("File" "Edit" "Options" "Buffers" "Tools" "Help")
  (map cadr (menu-bar-items)))

;;------------------------------------------------------------------
;; The menus added by filling them out from existing functionality
;;------------------------------------------------------------------

;; Each path reaches the command a click would run. The nesting is the
;; bar's own: a submenu's `(menu-item NAME KEYMAP)` binding is unwrapped
;; by `access_keymap`, as Emacs's is.
(test-equal "the new menu items reach their commands"
  '(tab-new print-buffer goto-line fill-region compile shell-command
           describe-mode describe-key)
  (list (%keymap-lookup *default-keymap* (kbd "<menu-bar> <file> <make-tab>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <file> <print> <print-buffer>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <edit> <goto> <go-to-line>"))
        (%keymap-lookup *default-keymap* (kbd "<menu-bar> <edit> <fill>"))
        (%keymap-lookup *default-keymap* (kbd "<menu-bar> <tools> <compile>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <tools> <shell-commands> <shell>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <help-menu> <describe> <describe-mode>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <help-menu> <describe> <describe-key-1>"))))

(test-equal "the Project submenu is Emacs's, in display order"
  '(project-open-file project-or-external-find-file project-find-dir
    project-dired project-vc-dir project-customize-dirlocals
    project-switch-project separator-project-programs project-compile
    project-shell project-eshell project-shell-command
    project-async-shell-command separator-project-buffers
    project-switch-to-buffer project-list-buffers project-kill-buffers
    separator-project-search project-find-regexp
    project-or-external-find-regexp project-query-replace-regexp
    project-execute-extended-command)
  (keymap-order menu-bar-project-menu))

(test-equal "the project items sit in the File, Edit, Tools and Buffers menus"
  '(project-find-file project-find-regexp project-query-replace-regexp
    project-compile project-shell project-switch-to-buffer
    project-list-buffers)
  (list (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <file> <project-open-file>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <edit> <search> <project-search>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <edit> <replace> <project-replace>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <tools> <project> <project-compile>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <tools> <project> <project-shell>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <tools> <project> <project-switch-to-buffer>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <tools> <project> <project-list-buffers>"))))

(test-equal "the Describe submenu is Emacs's, in display order"
  '(describe-mode describe-key-1 describe-command describe-function
    describe-variable describe-face list-keybindings
    separator-desc-mule describe-coding-system)
  (keymap-order menu-bar-describe-menu))

(test-equal "the new Describe items reach their commands"
  '(describe-command describe-face)
  (list (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <help-menu> <describe> <describe-command>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <help-menu> <describe> <describe-face>"))))

(test-equal "the Show/Hide items are the modes this tree has"
  '(line-number-mode column-number-mode size-indication-mode
    global-tab-line-mode tooltip-mode toggle-menu-bar-mode-from-frame
    toggle-tab-bar-mode-from-frame)
  (list (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <options> <showhide> <line-number-mode>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <options> <showhide> <column-number-mode>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <options> <showhide> <size-indication-mode>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <options> <showhide> <showhide-tab-line-mode>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <options> <showhide> <showhide-tooltip-mode>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <options> <showhide> <menu-bar-mode>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <options> <showhide> <showhide-tab-bar>"))))

(test-equal "the coding-system menu reaches the commands mule-cmds has"
  '(universal-coding-system-argument set-buffer-file-coding-system
    revert-buffer-with-coding-system describe-coding-system)
  (list (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <options> <mule> <set-various-coding-system> <universal-coding-system-argument>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <options> <mule> <set-various-coding-system> <set-buffer-file-coding-system>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <options> <mule> <set-various-coding-system> <revert-buffer-with-coding-system>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <options> <mule> <describe-coding-system>"))))

(define (item-property item key)
  ;; The raw value of KEY in a `(menu-item NAME CMD PROPS...)` list, as
  ;; `parse_menu_item` reads it: walk from the command, one element at a
  ;; time, and the keyword is the car with its value the cadr.
  ;;--------------------------------------------------------------
  (let loop ((rest (cddr item)))
    (cond ((or (not (pair? rest)) (not (pair? (cdr rest)))) #f)
          ((eq? (car rest) key) (cadr rest))
          (else (loop (cdr rest))))))

(define (showhide-binding key)
  ;; The raw binding of KEY in the Show/Hide menu.
  ;;--------------------------------------------------------------
  (hashv-ref (keymap-bindings
              (%keymap-lookup *default-keymap*
                             (kbd "<menu-bar> <options> <showhide>")))
             key))

;; `menu-bar-make-mm-toggle` must produce Emacs's item: the command is the
;; *symbol*, and the `:button` value's cdr is `(and (default-boundp 'MODE)
;; (default-value 'MODE))`. Getting the symbol from a template instead
;; would put the procedure there, which is true for ever.
(test-equal "a minor-mode toggle is Emacs's quoted item"
  '(line-number-mode (and (default-boundp (quote line-number-mode))
                          (default-value (quote line-number-mode))))
  (let ((item (showhide-binding 'line-number-mode)))
    (list (car (cddr item))
          (cdr (item-property item ':button)))))

;; The C's `default-boundp`/`default-value` pair, evaluated where the menu
;; evaluates it. `column-number-mode` starts off and is a `:global` mode,
;; so the macro's own state store (`set-default`) is what it reads.
(test-equal "the mm-toggle expression follows the mode's default"
  '(#f #t #f)
  (let* ((item (showhide-binding 'column-number-mode))
         (form (cdr (item-property item ':button))))
    (let ((off (eval form (current-module))))
      (set-default 'column-number-mode #t)
      (let ((on (eval form (current-module))))
        (set-default 'column-number-mode #f)
        (list off on (eval form (current-module)))))))

;; `transient-mark-mode` is a `define-minor-mode` over the buffer-local
;; reader; its item's form must answer the buffer's value, not a
;; procedure's truthiness.
(test-equal "the transient-mark toggle reads the buffer's mode"
  '(#t #f)
  (let ((ed (allocate-buffer)))
    (parameterize ((*current-buffer* ed))
      (let* ((map (%keymap-lookup *default-keymap*
                                 (kbd "<menu-bar> <options>")))
             (item (hashv-ref (keymap-bindings map) 'transient-mark-mode))
             (form (cdr (item-property item ':button))))
        (set-buffer-local-value! ed 'transient-mark-mode #t)
        (let ((on (eval form (current-module))))
          (set-buffer-local-value! ed 'transient-mark-mode #f)
          (list on (eval form (current-module))))))))

;; GNU Emacs's `popup-menu` (`menu-bar.el:2682`) takes
;; `(menu &optional position prefix from-menu-bar)`, so a Lisp caller
;; passes one or two arguments. It was defined with all four *required*
;; here, and the mode-line menus - whose seam calls `(popup-menu menu
;; event)` - raised "Wrong number of arguments" on every press. A #f map
;; short-circuits before `x-popup-menu`, so these calls reach only the
;; arity and the position normalisation.
(test-assert "popup-menu's three optional arguments are optional"
  (and (eq? (popup-menu #f) #f)
       (eq? (popup-menu #f #f) #f)))
(test-assert "popup-menu accepts the prefix and menu-bar arguments"
  (eq? (popup-menu #f #f #f #f) #f))

(test-equal "an item's key sequence reaches its command"
  '(save-buffer save-buffers-kill-terminal
                 undo mark-whole-buffer query-replace)
  (list (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <file> <save-buffer>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <file> <exit-emacs>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <edit> <undo>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <edit> <mark-whole-buffer>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <edit> <replace> <query-replace>"))))

;; Emacs 31.1: `(require 'easymenu)' then `menu-bar-separator' answers
;; `("--")' - `subr.el:7700`'s defconst, the old-style `(STRING . DEFN)'
;; binding whose `--' caption `parse_menu_item' draws as a rule. This was
;; written as `(menu-item "--")' from a memory of an older Emacs; the
;; easymenu differential caught it.
(test-equal "a separator is Emacs's old-style binding of two dashes"
  '("--")
  menu-bar-separator)

(test-equal "`menu-bar-final-items` is what `menu-bar.el` sets"
  '(help-menu)
  *menu-bar-final-items*)

;;------------------------------------------------------------------
;; The Buffers menu - the one that rebuilds itself
;;------------------------------------------------------------------

(test-equal "frame-or-buffer-changed-p answers only when the state moved"
  '(#f #t #f)
  (begin
    ;; The first call settles the state; the ones after it compare.
    (frame-or-buffer-changed-p)
    (let* ((same (frame-or-buffer-changed-p))
           (created (get-buffer-create "menu-bar-buffers-test"))
           (changed (frame-or-buffer-changed-p))
           (settled (frame-or-buffer-changed-p)))
      (list same changed settled))))

;; `FOR_EACH_LIVE_BUFFER' walks the buffer alist, where a killed buffer
;; is never present; our list can briefly hold one without a name, and
;; the old filter's `(string-ref (buffer-name b) 0)' crashed the editor
;; when a transient's menu buffer was killed mid-redisplay.
(test-equal "a nameless buffer in the buffer list is skipped, not crashed on"
  'ok
  ;; A buffer outside the list: a *listed* buffer renamed to #f would
  ;; stay listed and break every later menu update, which is the very
  ;; state this test is about the filter surviving.
  (let ((nameless (allocate-buffer)))
    (set!buffer-name nameless #f)
    (let ((before (*buffer-list*)))
      (guard (ex (else 'raised))
        (dynamic-wind
          (lambda () (*buffer-list* (cons (cons #f nameless) (*buffer-list*))))
          (lambda () (frame-or-buffer-changed-p))
          (lambda () (*buffer-list* before)))
        'ok))))

(test-assert "the Buffers menu lists a live buffer and the command entries"
  (begin
    (get-buffer-create "menu-bar-buffers-test")
    (menu-bar-update-buffers #t)
    (let ((order (keymap-order global-buffers-menu-map)))
      (and ;; the buffer entries come first, under events 0..n-1 ...
           (memv 0 order)
           ;; ... and the command entries after them, in Emacs's order.
           (let ((rest (memq 'command-separator order)))
             (and rest
                  (memq 'select-named-buffer (cdr rest))
                  (memq 'list-all-buffers
                        (cddr rest))
                  (memq 'select-buffer-in-project (cdddr rest))
                  (memq 'list-buffers-in-project (cddddr rest))))))))

(test-assert "a buffer entry is a name and a command"
  (begin
    (get-buffer-create "menu-bar-buffers-test")
    (menu-bar-update-buffers #t)
    (let ((raw (hashv-ref (keymap-bindings global-buffers-menu-map) 0 #f)))
      (and (pair? raw)
           (string? (car raw))
           (procedure? (cdr raw))
           ;; ...and the lookup answers the *command*, because a
           ;; `(STRING . DEFN)` binding is unwrapped by `access_keymap` -
           ;; which is what makes a click and a typed chord agree.
           (eq? (%keymap-lookup global-buffers-menu-map 0) (cdr raw))))))

(test-equal "a command's menu path is what describe-function prints"
  "File → Save"
  (let ((ed (allocate-buffer)))
    (parameterize ((*current-frame* (new-frame ed 24 80))
                   (*current-buffer* ed))
      (help-fns--insert-menu-bindings
       (list (kbd "<menu-bar> <file> <save-buffer>")) "")
      (buffer-string))))

;; The sentence, whole - it is `help-fns--key-bindings`' menu arm, which
;; had been a placeholder until `help-fns--insert-menu-bindings` was
;; ported. Emacs 31.1 prints exactly this line after "It is bound to C-x
;; C-s." with no blank line between (measured).
(test-assert "describe-function lists the menu a command is on"
  (let ((ed (allocate-buffer)))
    (parameterize ((*current-frame* (new-frame ed 24 80))
                   (*current-buffer* ed))
      (describe-function 'save-buffer)
      (with-current-buffer (get-buffer-create "*Help*")
        (and (string-contains
              (buffer-string)
              "It can also be invoked from the menu: File → Save.")
             #t)))))

;;------------------------------------------------------------------
;; The Edit menu's `:enable` forms
;;
;; Undo, Redo and Paste are greyed exactly when Emacs greys them, and the
;; *same* forms drive the tool bar's buttons (`tool-bar-add-item-from-menu`
;; copies the menu item, `:enable` included). Undo and Redo are Emacs 31's
;; own tests (`menu-bar.el:600`, `:611`) over the buffer's undo list; the
;; states below are the ones a user moves through: nothing to undo in a
;; fresh buffer, Undo live after an edit, Redo live and Undo spent once
;; the run ends, and Undo live again (the redo records are what it would
;; undo further) while the run is not the last command.
;;------------------------------------------------------------------

(define (edit-menu-enable-form key)
  ;; The raw `:enable` form of KEY's item in the Edit menu, as the menu
  ;; and the tool bar hold it.
  ;;--------------------------------------------------------------
  (let* ((map (%keymap-lookup *default-keymap* (kbd "<menu-bar> <edit>")))
         (item (hashv-ref (keymap-bindings map) (vector-ref (kbd key) 0))))
    ;; The binding is `(menu-item NAME CMD PROPS...)`: walk from the
    ;; command, one element at a time, and the `:enable` keyword is found
    ;; in the car position with its form in the cadr.
    (let loop ((rest (cddr item)))
      (cond ((or (not (pair? rest)) (not (pair? (cdr rest)))) #f)
            ((eq? (car rest) ':enable) (cadr rest))
            (else (loop (cdr rest)))))))

(define (edit-menu-enable key)
  ;; The form evaluated where the menu evaluates it - the editor's own
  ;; environment, which for this suite's purposes is the module the
  ;; formulas' names are imported into.
  ;;--------------------------------------------------------------
  (eval (edit-menu-enable-form key) (current-module)))

;; A fresh buffer, then an edit, then that edit undone - the same steps
;; `emacs -Q --batch` answers for (measured: `#f #f`, `#t #f`, then
;; `#f #t` with `last-command` still `undo`, and `#t #t` once it is not).
(test-equal '(#f #f  #t #f  #f #t  #t #t)
  (let* ((ed (allocate-buffer))
         (frame (new-frame ed 24 80)))
    (parameterize ((*current-frame* frame)
                   (*current-buffer* ed)
                   (*last-command* #f)
                   (*pending-undo-list* #f))
      (let ((fresh (list (edit-menu-enable "<undo>")
                         (edit-menu-enable "<undo-redo>"))))
        (with-current-buffer ed (insert "abc"))
        (let ((edited (list (edit-menu-enable "<undo>")
                            (edit-menu-enable "<undo-redo>"))))
          ;; The undo command as the menu would run it, with the command
          ;; loop's `last-command` promotion after it.
          (with-current-buffer ed (undo 1))
          (*last-command* undo)
          (let ((undone (list (edit-menu-enable "<undo>")
                              (edit-menu-enable "<undo-redo>"))))
            (*last-command* #f)
            (let ((settled (list (edit-menu-enable "<undo>")
                                 (edit-menu-enable "<undo-redo>"))))
              (append fresh edited undone settled))))))))

;; Paste: Emacs's form is "read-only off, and either the clipboard has an
;; owner or the kill ring is not empty" (`menu-bar.el:556`). The kill
;; ring here is `()` when empty - true in Scheme - so the form tests
;; `pair?`; a test display has no selection owner.
(test-equal '(#f #t)
  (let* ((ed (allocate-buffer))
         (frame (new-frame ed 24 80)))
    (parameterize ((*current-frame* frame)
                   (*current-buffer* ed)
                   (*kill-ring* '()))
      (let ((empty-ring (edit-menu-enable "<paste>")))
        (*kill-ring* (list "abc"))
        (list empty-ring (edit-menu-enable "<paste>"))))))

;;------------------------------------------------------------------
;; The Search submenu - `menu-bar.el:265-406`
;;------------------------------------------------------------------
;;
;; Every row below is Emacs 31.1's own answer on the same buffer,
;; measured with `emacs -Q --batch` first:
;;
;;   fwd "world" -> point 12, type `string`, ring car "world" with
;;   `isearch-case-fold-search` nil (the defvar's default outside a
;;   search) and `isearch-regexp-function` nil; re "wor.d" -> point 25
;;   and the regexp ring; repeat forward from 1 -> 12; backward "hello"
;;   -> point 1; an empty answer searches the ring's car -> 6 for
;;   "hello" and 12 for "wor.d".

(define (search-item-enable-form key)
  ;; The raw `:enable` of KEY's item in the Search submenu.
  ;;--------------------------------------------------------------
  (let* ((map (%keymap-lookup *default-keymap*
                             (kbd "<menu-bar> <edit> <search>")))
         (item (hashv-ref (keymap-bindings map) (vector-ref (kbd key) 0))))
    (item-property item ':enable)))

(test-begin "schemacs_editor_menu_bar_search")

(test-equal "the Search submenu is Emacs's, in display order"
  '(search-forward search-backward re-search-forward re-search-backward
    separator-repeat-search repeat-search-fwd repeat-search-back
    separator-tag-search project-search)
  (keymap-order menu-bar-search-menu))

(test-equal "the Search items reach their commands"
  '(nonincremental-search-forward nonincremental-search-backward
    nonincremental-re-search-forward nonincremental-re-search-backward
    nonincremental-repeat-search-forward
    nonincremental-repeat-search-backward)
  (list (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <edit> <search> <search-forward>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <edit> <search> <search-backward>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <edit> <search> <re-search-forward>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <edit> <search> <re-search-backward>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <edit> <search> <repeat-search-fwd>"))
        (%keymap-lookup *default-keymap*
                       (kbd "<menu-bar> <edit> <search> <repeat-search-back>"))))

;; `nonincremental-repeat-search-forward` with nothing to repeat:
;; `(error "No previous search")` (`menu-bar.el:279`). It has to run
;; before any search in this process - the type and the rings are
;; process state.
(test-equal "with no previous search, Repeat signals"
  '(error "No previous search")
  (let ((ed (allocate-buffer)))
    (parameterize ((*current-buffer* ed))
      (guard (e (else (list 'error (error-object-message e))))
        (nonincremental-repeat-search-forward)))))

;; The repeat items are enabled only when the last menu search's ring has
;; something to repeat (`menu-bar.el:374-385`).
(test-equal "Repeat is enabled only after a search"
  '(#f #t)
  (let ((before (eval (search-item-enable-form "<repeat-search-fwd>")
                      (current-module))))
    (let ((ed (allocate-buffer)))
      (parameterize ((*current-buffer* ed))
        (with-current-buffer ed
          (insert "hello world\nsecond world line\n")
          (goto-char 1)
          (nonincremental-search-forward "world"))
        (list before
              (eval (search-item-enable-form "<repeat-search-fwd>")
                    (current-module)))))))

(test-equal "the nonincremental search, Emacs 31.1's own answers"
  (list 12 'string "world" #f #f
        25 "wor.d"
        12
        1
        6 "hello"
        12)
  (let ((ed (allocate-buffer)))
    (parameterize ((*current-buffer* ed))
      (with-current-buffer ed
        (insert "hello world\nsecond world line\n")
        (goto-char 1))
      (with-current-buffer ed (goto-char 1))
      (nonincremental-search-forward "world")
        (let ((forward (point))
              (type menu-bar-last-search-type)
              (ring (car search-ring))
              (fold (get-text-property 0 'isearch-case-fold-search
                                       (car search-ring)))
              (function (get-text-property 0 'isearch-regexp-function
                                           (car search-ring))))
          (nonincremental-re-search-forward "wor.d")
          (let ((regexp (point))
                (regexp-ring (car regexp-search-ring)))
            (with-current-buffer ed (goto-char 1))
            (nonincremental-repeat-search-forward)
            (let ((repeat (point)))
              (nonincremental-search-backward "hello")
              (let ((back (point)))
                (with-current-buffer ed (goto-char 1))
                (nonincremental-search-forward "")
                (let ((empty (point))
                      (empty-ring (car search-ring)))
                  (with-current-buffer ed (goto-char 1))
                  (nonincremental-re-search-forward "")
                  (list forward type ring fold function
                        regexp regexp-ring repeat back empty empty-ring
                        (point))))))))))

(test-end "schemacs_editor_menu_bar_search")

;;--------------------------------------------------------------------
;; The Incremental Search submenu, and Default Search Options
;;--------------------------------------------------------------------

(test-begin "schemacs_editor_menu_bar_search_modes")

;; `menu-bar-i-search-menu` (`menu-bar.el:331`) in display order, less
;; the symbol-at-point entry (its `find-tag-default-bounds` is not
;; ported). The commands are symbols in the keymap, as the C's are.
(test-equal "the Incremental Search submenu is Emacs's"
  '(isearch-forward isearch-backward isearch-forward-regexp
    isearch-backward-regexp isearch-forward-word isearch-forward-symbol)
  (map (lambda (key)
         (%keymap-lookup *default-keymap*
                        (kbd (string-append
                              "<menu-bar> <edit> <i-search> " key))))
       '("<isearch-forward>" "<isearch-backward>"
         "<isearch-forward-regexp>" "<isearch-backward-regexp>"
         "<isearch-forward-word>" "<isearch-forward-symbol>")))

;; The Options menu's submenu, in display order: the C defines the
;; symbols, words, regexp and literal items in that source order, and
;; `define-key` prepends. "Fold Characters" is not carried.
(test-equal "Default Search Options has Emacs's items"
  '(case-fold-search custom-separator regular-search regexp-search
    word-search-regexp isearch-symbol-regexp)
  (keymap-order menu-bar-search-options-menu))

(define (search-option-binding key)
  ;; The raw `(menu-item ...)` of KEY in the Default Search Options
  ;; menu, as `parse_menu_item` sees it.
  ;;--------------------------------------------------------------
  (hashv-ref (keymap-bindings
              (%keymap-lookup *default-keymap*
                             (kbd "<menu-bar> <options> <search-options>")))
             key))

;; Each item sets `search-default-mode' and says so, exactly as the C's
;; inline lambdas do. The modes are parameters - `(search-default-mode)`
;; is the value - and the two function modes are the procedures from
;; `isearch.scm`.
(test-equal "the search-mode items set search-default-mode"
  '(#t #t #t #f)
  (let ((regexp (begin (menu-bar-search-regexp) (search-default-mode)))
        (word (begin (menu-bar-search-words) (search-default-mode)))
        (symbol (begin (menu-bar-search-symbols) (search-default-mode)))
        (literal (begin (menu-bar-search-literal) (search-default-mode))))
    (list regexp
          (eq? word word-search-regexp)
          (eq? symbol isearch-symbol-regexp)
          literal)))

;; The radio state is the C's `(:radio . FORM)`; the form is evaluated
;; where the menu evaluates it (the ambient user module), so it calls
;; the parameter and compares against the procedure.
(test-equal "the radio expressions read the current mode"
  '(#t #f)
  (let ((form (cdr (item-property
                    (search-option-binding 'regexp-search) ':button))))
    (menu-bar-search-regexp)
    (list (eval form (current-module))
          (begin (menu-bar-search-literal)
                 (eval form (current-module))))))

;; "Ignore Case" is `toggle-case-fold-search`, generated in Emacs by
;; `menu-bar-make-toggle-command`: the item names that command and its
;; button is the variable. The toggle flips the global
;; `case-fold-search` and answers the new value.
(test-equal "Ignore Case toggles case-fold-search"
  '(toggle-case-fold-search #f #t)
  (let ((item (search-option-binding 'case-fold-search)))
    (toggle-case-fold-search)
    (let ((off (*case-fold-search*)))
      (toggle-case-fold-search)
      (list (car (cddr item)) off (*case-fold-search*)))))

(test-end "schemacs_editor_menu_bar_search_modes")

;; The debugger toggles. Emacs makes them with
;; `menu-bar-make-toggle-command` as a side effect of defining the
;; Options menu; their variable is a `define-custom` parameter here, so
;; the setter is the call spelling and the commands are written out. The
;; item's `:button` form is the tree's tick - it calls the parameter and
;; treats the empty list as nil, which is Emacs's `(and t '())` being
;; unticked.
(test-begin "schemacs_editor_menu_bar_debugger_toggles")

(test-equal "the debugger toggles flip their options"
  '(#t #f #t #f)
  (parameterize ((debug-on-error #f) (debug-on-quit #f))
    (toggle-debug-on-error)
    (let ((error-on (debug-on-error)))
      (toggle-debug-on-error)
      (toggle-debug-on-quit)
      (let ((error-off (debug-on-error))
            (quit-on (debug-on-quit)))
        (toggle-debug-on-quit)
        (list error-on error-off quit-on (debug-on-quit))))))

(define (options-binding key)
  ;; The raw `(menu-item ...)` of KEY in the Options menu.
  ;; `%keymap-lookup` answers the command - `get_keyelt`'s coercion - so
  ;; the item itself is read from the bindings table, as
  ;; `search-option-binding` does for its submenu.
  ;;--------------------------------------------------------------
  (hashv-ref (keymap-bindings menu-bar-options-menu) key))

(test-equal "the Options menu carries the two debugger items"
  '("Enter Debugger on Error" "Enter Debugger on Quit/C-g")
  (list (list-ref (options-binding 'debug-on-error) 1)
        (list-ref (options-binding 'debug-on-quit) 1)))

(test-equal "the tick is on for a list value and off for the empty one"
  '(#t #f)
  (let ((form (cdr (item-property (options-binding 'debug-on-error)
                                  ':button))))
    (parameterize ((debug-on-error '(scan-error)))
      (let ((on (eval form (current-module))))
        (parameterize ((debug-on-error '()))
          (list on (eval form (current-module))))))))

(test-end "schemacs_editor_menu_bar_debugger_toggles")

;;----------------------------------------------------------------
;; Save Options (`menu-bar.el:796`) and its Blink Cursor entry. The
;; mode's command is hand-written (`frame.scm`), but it is declared with
;; `custom-declare-variable` the way `define-minor-mode` declares a
;; `:global` mode's variable, which is what makes
;; `customize-mark-to-save` able to read and save it - and why it is in
;; the command's first list.
;;----------------------------------------------------------------
(test-begin "schemacs_editor_menu_bar_save_options")

(test-assert "Blink Cursor mode is a Custom variable"
             (custom-variable-p 'blink-cursor-mode))

(test-equal "an option off its standard is marked with its value"
  '(#t (#f))
  (parameterize ((*blink-cursor-mode* #f))
    (list (customize-mark-to-save 'blink-cursor-mode)
          (get 'blink-cursor-mode 'saved-value))))

(test-equal "and at the standard there is nothing to save"
  '(#f #f)
  (parameterize ((*blink-cursor-mode* #t))
    (put 'blink-cursor-mode 'saved-value #f)
    (list (customize-mark-to-save 'blink-cursor-mode)
          (get 'blink-cursor-mode 'saved-value))))

(test-equal "the Options item's tick follows the mode"
  '(#f #t)
  (let ((form (cdr (item-property (options-binding 'blink-cursor-mode)
                                  ':button))))
    (parameterize ((*blink-cursor-mode* #f))
      (let ((off (eval form (current-module))))
        (parameterize ((*blink-cursor-mode* #t))
          (list off (eval form (current-module))))))))

(test-end "schemacs_editor_menu_bar_save_options")

;;----------------------------------------------------------------
;; The Customize submenu (`menu-bar.el:670`, bound in Options at
;; `:1531'). Emacs 31.1's display order, measured with `map-keymap' on
;; its own `menu-bar-custom-menu'.
;;----------------------------------------------------------------

(test-begin "schemacs_editor_menu_bar_customize")

(test-equal "the Customize submenu's display order is Emacs's"
  '(customize-themes customize customize-browse separator-3
    customize-saved customize-changed separator-2
    customize-option customize-face customize-group separator-1
    customize-apropos customize-apropos-options customize-apropos-faces)
  (keymap-order menu-bar-custom-menu))

(test-equal "its item names are Emacs's"
  '("Custom Themes" "Top-level Emacs Customization Group"
    "Browse Customization Groups" "Saved Options" "New Options..."
    "Specific Option..." "Specific Face..." "Specific Group..."
    "All Settings Matching..." "Options Matching..." "Faces Matching...")
  (let loop ((events (keymap-order menu-bar-custom-menu)) (out '()))
    (cond ((null? events) (reverse out))
          ((memq (car events)
                 '(separator-1 separator-2 separator-3))
           (loop (cdr events) out))
          (else
           (loop (cdr events)
                 (cons (cadr (hashv-ref (keymap-bindings menu-bar-custom-menu)
                                        (car events)))
                       out))))))

(test-assert "the Options menu carries it under `customize'"
             (let ((item (options-binding 'customize)))
               (and item
                    (equal? (cadr item) "Customize Emacs")
                    (eq? (list-ref item 2) menu-bar-custom-menu))))

(test-assert "a click's key path reaches the theme chooser"
             (eq? (%keymap-lookup *default-keymap*
                                 (kbd "<menu-bar> <options> <customize> <customize-themes>"))
                  'customize-themes))

(test-assert "`customize-themes' is autoloadable before its library loads"
             ;; `command-record-named' consults `%command-autoloads',
             ;; which names `(schemacs cus-theme)' for it.
             (and (command-record-named "customize-themes") #t))

(test-end "schemacs_editor_menu_bar_customize")

(test-end "schemacs_editor_menu_bar_menus")
