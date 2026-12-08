;; `cus-edit.el`'s menu and tool bar: the Custom mode's own menu bar
;; (`Custom-mode-menu`), the `:custom-menu` submenus `custom-menu-create`
;; builds, and the tool bar `Custom-mode` assembles from
;; `custom-commands`. A suite of its own, in its own process, because
;; `(schemacs tool-bar)` is imported to install the Custom tool bar's
;; item builder, and tool-bar loads menu-bar - which has the side effect
;; the other menu suites separate themselves from.
;;
;; The expectations are Emacs 31.1's: the item order is what Emacs's
;; `easy-menu-define` produces for the same `custom-commands` (display
;; order, so the label-keys are the command vectors' names), and the
;; hidden entries are the two whose `:visible` form is
;; `(custom--saving-possible-p)` in a session with no init file - Emacs
;; leaves their keys in the map bound to nil, which is what ours does.

(import
 (scheme base)
 (only (guile) hashv-ref eval)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display *user-init-file*)
 (only (schemacs frame) new-frame *current-frame* *echo-area-buffer*
       *default-frame-alist* frame-selected-window set-window-buffer!
       *frame-list*)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       with-current-buffer get-buffer buffer-local-value current-buffer
       current-local-map major-mode)
 (only (schemacs editfns) buffer-string)
 (only (schemacs character) kbd)
 (only (schemacs keymap) %keymap-lookup keymap-order keymap-prompt
       keymap-bindings)
 (only (schemacs fns) nth plist-get)
 (only (schemacs wid-edit) widget-get widget-put widget-value)
 (only (schemacs core seq) seq-some)
 (only (schemacs custom) custom--getter)
 (only (schemacs cus-edit)
       customize-option custom-options custom-variable-menu-create
       custom-face-menu-create custom-group-menu-create custom-menu-create
       customize-menu-create Custom-mode-menu custom-mode-map
       custom-reset-extended-menu custom-commands
       custom-buffer-verbose-help)
 (only (schemacs tool-bar) tool-bar-map)
 ;; Installs the Custom tool bar's builder (and loads menu-bar).
 (schemacs tool-bar))

(define (intern-label label) (string->symbol label))

(define (item-properties item)
  ;; A `menu-item`'s property plist: `(menu-item NAME DEF . PROPS)`.
  (cdddr item))

(define *display* (make <test-display>))
(current-display *display*)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))
(define ed (allocate-buffer))
(define frame (new-frame ed 40 100))

(define (custom-buffer name)
  (get-buffer (string-append "*Customize Option: " name "*")))

(test-begin "schemacs_editor_cus_edit_menu")

(parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
               (*frame-list* (list frame)))
  (set-window-buffer! (frame-selected-window frame) ed)
  (*current-buffer* ed)
  (customize-option 'custom-buffer-verbose-help)

  ;;----------------------------------------------------------------
  ;; The mode's own menu bar.
  ;;----------------------------------------------------------------

  (test-equal "the Custom buffer is in Custom-mode" 'Custom-mode
              (with-current-buffer (custom-buffer "Custom Buffer Verbose Help")
                (major-mode)))
  (test-assert "its local map is custom-mode-map"
               (with-current-buffer (custom-buffer "Custom Buffer Verbose Help")
                 (eq? (current-local-map) custom-mode-map)))
  (test-equal "the menu bar carries a Custom menu"
              "Custom"
              (with-current-buffer (custom-buffer "Custom Buffer Verbose Help")
                (keymap-prompt (%keymap-lookup (current-local-map)
                                              (kbd "<menu-bar> <custom>")))))

  ;; Emacs's `custom-commands' order, as easy-menu turns vectors into
  ;; label-keyed items - the two saving-only entries are bound to nil in
  ;; a session with no init file (Emacs leaves the keys present).
  (test-equal "the Custom menu's items are Emacs's, in order"
              (map intern-label
                   '("Customize" " Apply " " Apply and Save " " Undo Edits "
                     " Reset Customizations " " Erase Customizations "
                     " Toggle hiding all values " " Help for Customize "
                     " Exit "))
              (with-current-buffer (custom-buffer "Custom Buffer Verbose Help")
                (keymap-order (%keymap-lookup (current-local-map)
                                             (kbd "<menu-bar> <custom>")))))
  (test-equal "a command item is the `menu-item' for its command"
              'Custom-set
              (let ((binding
                     (with-current-buffer (custom-buffer "Custom Buffer Verbose Help")
                       (hashv-ref (keymap-bindings
                                  (%keymap-lookup (current-local-map)
                                                 (kbd "<menu-bar> <custom>")))
                                 (intern-label " Apply ")))))
                (list-ref binding 2)))
  (test-assert "the saving-only item is an explicit nil binding"
               (with-current-buffer (custom-buffer "Custom Buffer Verbose Help")
                 (not (hashv-ref
                       (keymap-bindings
                        (%keymap-lookup (current-local-map)
                                       (kbd "<menu-bar> <custom>")))
                       (intern-label " Apply and Save ")))))
  (test-assert "the Customize submenu is filtered at display time"
               (with-current-buffer (custom-buffer "Custom Buffer Verbose Help")
                 (procedure?
                  (plist-get
                   (item-properties
                    (hashv-ref
                     (keymap-bindings
                      (%keymap-lookup (current-local-map)
                                     (kbd "<menu-bar> <custom>")))
                     'Customize))
                   ':filter))))

  ;;----------------------------------------------------------------
  ;; `customize-menu-create` and `custom-menu-create`.
  ;;----------------------------------------------------------------

  (let* ((spec (customize-menu-create 'customize))
         (filter (list-ref spec 2))
         (items (filter #f)))
    (test-equal "customize-menu-create makes a filtered Customize menu"
                '("Customize" :filter) (list (car spec) (list-ref spec 1)))
    (test-equal "the filter's first item is the Customize group entry"
                "Customize..."
                (vector-ref (car items) 0))
    (test-assert "its command is a procedure (the group's choice)"
                 (procedure? (vector-ref (car items) 1)))
    (test-equal "a separator follows the group entry" "--"
                (list-ref items 1))
    (test-assert "and the subgroups are filtered submenus"
                 (let loop ((rest items))
                   (cond ((null? rest) #f)
                         ((and (pair? (car rest))
                               (equal? (car (car rest)) "Widgets"))
                          (procedure? (list-ref (car rest) 2)))
                         (else (loop (cdr rest)))))))

  (let ((menu (custom-menu-create 'custom-buffer)))
    (test-equal "custom-menu-create's title names the group" "Custom Buffer"
                (car menu))
    (test-equal "its second element is the group's own entry" "--"
                (list-ref menu 2))
    (test-assert "and a boolean member is a toggle item"
                 (let loop ((items (cddr menu)))
                   (cond ((null? items) #f)
                         ((and (vector? (car items))
                               (equal? (vector-ref (car items) 0)
                                       "Custom Buffer Verbose Help..."))
                          (let ((v (car items)))
                            (and (eq? (vector-ref v 2) ':style)
                                 (eq? (vector-ref v 3) 'toggle))))
                         (else (loop (cdr items)))))))

  (let* ((vm (custom-variable-menu-create #f 'custom-buffer-verbose-help))
         (form (vector-ref vm 5))
         (saved (custom-buffer-verbose-help)))
    (test-equal "a boolean variable's item is a toggle" 'toggle
                (vector-ref vm 3))
    (custom-buffer-verbose-help #f)
    (test-equal "whose :selected form reads the option" #f
                (eval form (current-module)))
    (custom-buffer-verbose-help #t)
    (test-equal "and follows it" #t (eval form (current-module)))
    (custom-buffer-verbose-help saved))
  (test-equal "a face's menu entry names the face and a command"
              (list "Custom Buffer Verbose Help..." #t)
              (let ((fm (custom-face-menu-create #f 'custom-buffer-verbose-help)))
                (list (vector-ref fm 0) (procedure? (vector-ref fm 1)))))
  (let ((gm (custom-group-menu-create #f 'custom-buffer)))
    (test-equal "a group's menu entry is a filtered submenu"
                (list "Custom Buffer" ':filter)
                (list (car gm) (list-ref gm 1)))
    (test-equal "whose filter builds the group's Custom menu"
                "Custom Buffer..."
                (vector-ref (car ((list-ref gm 2) #f)) 0)))

  ;;----------------------------------------------------------------
  ;; The reset menu's enable forms (these used to be never-called
  ;; thunks, so every item was enabled for ever).
  ;;----------------------------------------------------------------

  (let ((item (hashv-ref (keymap-bindings custom-reset-extended-menu)
                        'Custom-reset-current)))
    (test-assert "the reset item's :enable is a form, not a procedure"
                 (list? (plist-get (item-properties item) ':enable)))
    (with-current-buffer (custom-buffer "Custom Buffer Verbose Help")
      (widget-put (car (custom-options)) ':custom-state 'modified)
      (test-equal "and it is true for a modified widget" #t
                  (eval (plist-get
                         (item-properties
                          (hashv-ref (keymap-bindings custom-reset-extended-menu)
                                     'Custom-reset-current))
                         ':enable)
                        (current-module)))
      (widget-put (car (custom-options)) ':custom-state 'standard)
      (test-equal "and false for a standard one" #f
                  (eval (plist-get
                         (item-properties
                          (hashv-ref (keymap-bindings custom-reset-extended-menu)
                                     'Custom-reset-current))
                         ':enable)
                        (current-module)))))

  ;;----------------------------------------------------------------
  ;; The tool bar.
  ;;----------------------------------------------------------------

  (let ((tb (with-current-buffer (custom-buffer "Custom Buffer Verbose Help")
              (buffer-local-value (current-buffer) 'tool-bar-map #f))))
    (test-assert "the Custom buffer has its own tool bar map"
                 (and tb (not (eq? tb tool-bar-map))))
    (test-equal "with the items saveable in this session, in order"
                (map intern-label
                     '(" Apply " " Undo Edits " " Reset Customizations "
                       " Toggle hiding all values " " Help for Customize "
                       " Exit "))
                (keymap-order tb))
    (let ((item (hashv-ref (keymap-bindings tb) (intern-label " Apply "))))
      (test-assert "each item carries an image"
                   (plist-get (item-properties item) ':image))
      (test-equal "and the label custom-commands gives it" "Apply"
                  (plist-get (item-properties item) ':label))
      (test-equal "and it runs the menu's command" 'Custom-set
                  (list-ref item 2))))

  ;;----------------------------------------------------------------
  ;; `custom-options` is per buffer (`defvar-local` in Emacs).
  ;;----------------------------------------------------------------

  (customize-option 'custom-search-field)
  (test-assert "a second Custom buffer keeps its own options"
               (and (eq? (with-current-buffer (custom-buffer "Custom Search Field")
                           (widget-value (car (custom-options))))
                         'custom-search-field)
                    (eq? (with-current-buffer (custom-buffer "Custom Buffer Verbose Help")
                           (widget-value (car (custom-options))))
                         'custom-buffer-verbose-help))))

(test-end "schemacs_editor_cus_edit_menu")
