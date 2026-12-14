(define-library (schemacs tmm)
  ;; GNU Emacs's `lisp/tmm.el': text-mode access to the menu bar.
  ;; Ported in the file's order.
  ;;
  ;; Representation notes:
  ;;   * the `defcustom`s are starred parameters read by calling;
  ;;   * the variables `tmm-prompt' and its helpers share dynamically
  ;;     (Emacs `let`-binds them) are parameters, bound with
  ;;     `parameterize`;
  ;;   * `tmm--history` is this tree's `<history>` record (a history is a
  ;;     record here, not a symbol whose value is a list);
  ;;   * `tmm-get-keymap`'s `eval` of a menu item's title/visibility/
  ;;     enable forms evaluates in `(current-module)`, as
  ;;     `menu-item-eval-property` does;
  ;;   * the `isearch-mode` arm of `tmm-menubar` (`isearch-tmm-menubar`)
  ;;     is a named gap: this tree's isearch is a command-level loop
  ;;     with no suspendable mode variable or `with-isearch-suspended`.

  (import
    (scheme base)
    (scheme char)
    (scheme eval)
    (only (guile) catch throw current-module caddr cdddr)
    (only (schemacs data) aref functionp indirect-function /= symbolp)
    (only (schemacs buffer)
          current-buffer buffer-name set-buffer-modified-p with-current-buffer
          get-buffer current-local-map use-local-map *inhibit-read-only*)
    (only (schemacs editfns)
          point point-min point-max goto-char delete-region insert
          buffer-substring eobp save-excursion format propertize)
    (only (schemacs search)
          string-match match-beginning match-end looking-at re-search-forward
          search-forward search-backward regexp-quote)
    (only (schemacs subr)
          string-prefix-p delq run-hooks suppress-keymap cdr-safe car-safe)
    (only (schemacs fns)
          concat nth nthcdr plist-get mapcar copy-sequence string-search)
    (only (schemacs core text-property-search)
          text-property-search-forward prop-match-beginning)
    (only (schemacs textprop)
          get-text-property get-char-property next-single-property-change
          previous-single-property-change next-single-char-property-change
          put-text-property add-text-properties remove-text-properties)
    (only (schemacs character) char-to-string kbd string-width)
    (only (schemacs casefiddle) upcase downcase)
    (only (schemacs symbol-props) get put)
    (only (schemacs keymap)
          keymapp map-keymap make-sparse-keymap define-key
          make-composed-keymap key-description *default-keymap*)
    (only (schemacs keyboard) where-is-internal)
    (only (schemacs command)
          define-command call-interactively *last-command-event*)
    (only (schemacs minibuf) try-completion)
    (only (schemacs minibuffer)
          completing-read-default minibuffer-with-setup-hook
          *completion-setup-hook* minibuffer-completion-help
          minibuffer-prompt-end delete-minibuffer-contents choose-completion
          exit-minibuffer self-insert-and-exit completion-table-with-metadata
          make<history> history-entries set!history-entries)
    (only (schemacs window)
          get-buffer-window switch-to-buffer-other-window)
    (only (schemacs frame)
          frame-width window-body-width selected-frame)
    (only (schemacs xdisp)
          get-display-property fit-window-to-buffer
          *menu-bar-update-hook* *activate-menubar-hook*)
    (only (schemacs menu-bar)
          menu-bar-keymap menu-bar-item-at-x *tmm-menubar-function*)
    (only (schemacs faces) defface)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs subr) posn-x-y event-start))

  (export
   *tmm-mid-prompt* *tmm-completion-prompt* *tmm-shortcut-style*
   *tmm-shortcut-words* *tmm-shortcut-inside-entry*
   *tmm-short-cuts* *tmm-old-mb-map* *tmm-c-prompt* *tmm-km-list*
   *tmm-next-shortcut-digit* *tmm-table-undef*
   tmm-menubar tmm-menubar-mouse tmm-prompt tmm-add-shortcuts
   tmm--shorten-space-width tmm-add-one-shortcut
   tmm-clear-self-insert-and-exit tmm-define-keys
   tmm-completion-delete-prompt tmm-remove-inactive-mouse-face
   tmm--completion-setup-hook tmm-shortcut tmm-goto-completions
   tmm-get-keymap)

  (begin
    (defgroup 'tmm ()
      "Text mode access to menu-bar."
      :prefix "tmm-"
      :group 'menu)

    (define-custom *tmm-mid-prompt* "==>"
      "String to insert between shortcut and menu item.
If nil, there will be no shortcuts.  It should not consist only of spaces,
or else the correct item might not be found in the `*Completions*' buffer."
      :type '(choice (const :tag "No shortcuts" nil) string) :group 'tmm)

    (define-custom *tmm-completion-prompt*
      (string-append
       "Press M-v/PageUp key to reach this buffer from the minibuffer.\n"
       "Alternatively, You can use Up/Down keys (or your History keys) to change\n"
       "the item in the minibuffer, and press RET when you are done, or press\n"
       "the %s to pick up your choice.\n"
       "Type ^ to go to the parent menu.  Type C-g or ESC ESC ESC to cancel.\n")
      "Help text to insert on the top of the completion buffer.
To save space, you can set this to nil,
in which case the standard introduction text is deleted too."
      :type '(choice string (const nil)) :group 'tmm)

    (define-custom *tmm-shortcut-style* '(downcase upcase)
      "What letters to use as menu shortcuts.
Must be either one of the symbols `downcase' or `upcase',
or else a list of the two in the order you prefer."
      :type '(choice (const downcase)
                     (const upcase)
                     (repeat (choice (const downcase) (const upcase))))
      :group 'tmm)

    (define-custom *tmm-shortcut-words* 2
      "How many successive words to try for shortcuts, nil means all.
If you use only one of `downcase' or `upcase' for `tmm-shortcut-style',
specify nil for this variable."
      :type '(choice integer (const nil)) :group 'tmm)

    (define-custom *tmm-shortcut-inside-entry* #f
      "Highlight the shortcut character in the menu entry's string.
When non-nil, the first menu-entry's character that acts as a shortcut
is displayed with the `highlight' face to help identify it.  The
`tmm-mid-prompt' string is not used then."
      :type 'boolean :group 'tmm :version "31.1")

    (defface 'tmm-inactive
      '((t :inherit shadow))
      "Face used for inactive menu items."
      ':group 'tmm)

    ;; Internal dynamic state (Emacs `defvar`s `let`-bound by tmm-prompt).
    (define *tmm-short-cuts* (make-parameter '()))
    (define *tmm-old-mb-map* (make-parameter #f))
    (define *tmm-c-prompt* (make-parameter #f))
    (define *tmm-km-list* (make-parameter '()))
    (define *tmm-next-shortcut-digit* (make-parameter 48))
    (define *tmm-table-undef* (make-parameter '()))

    ;; The history is a `<history>` record here (see the header).
    (define tmm--history (make<history> '()))

    (define (%tmm-nil? x) (or (not x) (null? x)))
    (define (%tmm-nonnil x) (not (%tmm-nil? x)))
    (define (%tmm-car x) (if (pair? x) (car x) #f))
    (define (%tmm-cdr x) (if (pair? x) (cdr x) #f))
    (define (%tmm-assoc-cdr key alist)
      (let ((cell (assoc key alist)))
        (if (pair? cell) (cdr cell) #f)))

    (define (%tmm-eval form)
      ;; Emacs's `eval` evaluates a self-evaluating string to itself; in
      ;; Scheme `(eval "x")` would read the string as code.
      (if (or (string? form) (number? form) (char? form) (boolean? form))
          form
          (eval form (current-module))))

    (define (%tmm-case style c)
      ;; Apply `tmm-shortcut-style`'s symbol case operation to integer C.
      (let ((ch (integer->char c)))
        (char->integer (if (eq? style 'downcase)
                           (downcase ch)
                           (upcase ch)))))

    (define-command (tmm-menubar . rest)
      "Text-mode emulation of looking and choosing from a menubar.
See the documentation for `tmm-prompt'.
X-POSITION, if non-nil, specifies a horizontal position within the menu bar;
we make that menu bar item (the one at that position) the default choice.

Note that \\[menu-bar-open] by default drops down TTY menus; if you want it
to invoke `tmm-menubar' instead, customize the variable
`tty-menu-open-use-tmm' to a non-nil value."
      (interactive)
      ;; The Emacs `isearch-mode` arm (`isearch-tmm-menubar`) is not
      ;; carried - see the header.
      (let* ((x-position (if (pair? rest) (car rest) #f))
             (menu-bar (menu-bar-keymap))
             (menu-bar-item-cons (and x-position
                                      (menu-bar-item-at-x x-position))))
        (tmm-prompt menu-bar #f
                    (and menu-bar-item-cons (car menu-bar-item-cons)))))

    (define-command (tmm-menubar-mouse event)
      "Text-mode emulation of looking and choosing from a menubar.
This command is used when you click the mouse in the menubar
on a console which has no window system but does have a mouse.
See the documentation for `tmm-prompt'."
      (interactive "e")
      (tmm-menubar (car (posn-x-y (event-start event)))))

    (define (tmm-prompt menu . rest)
      "Text-mode emulation of calling the bindings in keymap.
Creates a text-mode menu of possible choices.  You can access the elements
in the menu in two ways:
   *)  via history mechanism from minibuffer;
   *)  Or via completion-buffer that is automatically shown.
The last alternative is currently a hack, you cannot use mouse reliably.

MENU is like the MENU argument to `x-popup-menu': either a
keymap or an alist of alists.
DEFAULT-ITEM, if non-nil, specifies an initial default choice.
Its value should be an event that has a binding in MENU.
NO-EXECUTE, if non-nil, means to return the command the user selects
instead of executing it.
PATH is a stack that keeps track of your path through sub-menus.  It
is used to go back through those sub-menus."
      (let ((in-popup (and (pair? rest) (car rest)))
            (default-item (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (no-execute (and (pair? rest) (pair? (cdr rest))
                             (pair? (cddr rest)) (caddr rest)))
            (path (and (pair? rest) (pair? (cdr rest))
                       (pair? (cddr rest)) (pair? (cdddr rest))
                       (car (cdddr rest)))))
        (parameterize ((*tmm-km-list* '())
                       (*tmm-table-undef* '())
                       (*tmm-c-prompt* #f)
                       (*tmm-old-mb-map* #f)
                       (*tmm-short-cuts* '()))
          (let ((gl-str "Menu bar")
                (out #f) (history-len 0) (chosen-string #f) (choice #f)
                (not-menu (not (keymapp menu))))
            (run-hooks (*activate-menubar-hook*))
            ;; Compute *tmm-km-list* from MENU.
            (if (not not-menu)
                (map-keymap (lambda (k v) (tmm-get-keymap (cons k v))) menu)
                (for-each
                 (lambda (elt)
                   (cond
                    ((string? elt) (set! gl-str elt))
                    ((or (not elt) (null? elt)) #f)
                    ((pair? elt) (tmm-get-keymap elt not-menu))
                    ((vector? elt)
                     (let loop ((i 0))
                       (when (< i (vector-length elt))
                         (tmm-get-keymap (cons i (vector-ref elt i)) not-menu)
                         (loop (+ i 1)))))))
                 menu))
            ;; Choose an element of *tmm-km-list*; put it in choice.
            (if (and not-menu (= 1 (length (*tmm-km-list*))))
                (set! choice (%tmm-cdr (car (*tmm-km-list*))))
                (let ((index-of-default 0))
                  (when (null? (*tmm-km-list*))
                    (error "Empty menu reached"))
                  (*tmm-km-list*
                   (if (*tmm-mid-prompt*)
                       (tmm-add-shortcuts (*tmm-km-list*))
                       (reverse (*tmm-km-list*))))
                  ;; Find the default item's index within the menu bar.
                  (when default-item
                    (let* ((entries
                            (if (keymapp menu)
                                (let ((acc '()))
                                  (map-keymap
                                   (lambda (k v)
                                     (set! acc (cons (cons k v) acc)))
                                   menu)
                                  (reverse acc))
                                menu)))
                      (let loop ((tail entries) (visible #f))
                        (when (and (pair? tail)
                                   (not (eq? (%tmm-car (car tail)) default-item)))
                          (let ((binding (%tmm-cdr (car tail))))
                            (when (and (pair? binding)
                                       (or (string? (car binding))
                                           (and (eq? (car binding) 'menu-item)
                                                (let ((cell
                                                       (let loop2 ((p (if (and (pair? binding)
                                                                               (pair? (cdr binding))
                                                                               (pair? (cddr binding)))
                                                                          (cdddr binding)
                                                                          '())))
                                                         (cond ((not (pair? p)) #f)
                                                               ((eq? (car p) ':visible)
                                                                (and (pair? (cdr p))
                                                                     (list (cadr p))))
                                                               (else (loop2 (cddr p)))))))
                                                  (if cell
                                                      (let ((vis (car cell)))
                                                        (or (not vis) (null? vis)
                                                            (%tmm-eval vis)))
                                                      #t)))))
                              (set! index-of-default (+ index-of-default 1))))
                          (loop (cdr tail) visible)))))
                  (let ((prompt
                         (concat "^"
                                 (if (and (string? (*tmm-mid-prompt*))
                                          (not (*tmm-shortcut-inside-entry*)))
                                     (concat "." (regexp-quote (*tmm-mid-prompt*)))
                                     ""))))
                    (set!history-entries
                     tmm--history
                     (reverse
                      (delq #f
                            (mapcar
                             (lambda (elt)
                               (if (string-match prompt (car elt))
                                   (car elt)
                                   #f))
                             (*tmm-km-list*)))))
                    (set! history-len (length (history-entries tmm--history)))
                    (*tmm-c-prompt*
                     (nth (- history-len 1 index-of-default)
                          (history-entries tmm--history)))
                    (set! out
                          (if default-item
                              (car (nth index-of-default (*tmm-km-list*)))
                              (minibuffer-with-setup-hook
                                  (lambda ()
                                    (*tmm-old-mb-map* (tmm-define-keys #t)))
                                (lambda ()
                                  (parameterize
                                      ((*completion-setup-hook*
                                        (append (*completion-setup-hook*)
                                                (list tmm--completion-setup-hook))))
                                    (completing-read-default
                                     (concat gl-str
                                             " (up/down to change, PgUp to menu): ")
                                     (completion-table-with-metadata
                                      (*tmm-km-list*)
                                      '((category . tmm)
                                        (eager-display . #t)
                                        (display-sort-function . identity)
                                        (cycle-sort-function . identity)))
                                     #f #t #f tmm--history
                                     (reverse (history-entries tmm--history)))))))))))
            ;; CHOICE is now (STRING . MEANING).  Separate the two parts.
            (if (and (string? out) (string=? out "^"))
                (set! choice (cons out out))
                (begin
                  (set! choice (%tmm-assoc-cdr out (*tmm-km-list*)))
                  (when (and (%tmm-nil? choice)
                             (string? out)
                             (*tmm-c-prompt*)
                             (string-prefix-p (*tmm-c-prompt*) out))
                    (set! out (substring out (string-length (*tmm-c-prompt*))))
                    (set! choice (%tmm-assoc-cdr out (*tmm-km-list*))))
                  (when (and (%tmm-nil? choice) out)
                    (set! out (try-completion out (*tmm-km-list*)))
                    (if (string? out)
                        (set! choice (%tmm-assoc-cdr out (*tmm-km-list*)))
                        (set! choice #f)))))
            (set! chosen-string (%tmm-car choice))
            (set! choice (%tmm-cdr choice))
            (cond
             ((and (string? choice) (string=? choice "^"))
              ;; User wants to go up: do it first.
              (if (pair? path)
                  (tmm-prompt (car path) in-popup #f #f (cdr path))
                  #f))
             (in-popup choice)
             (not-menu
              (tmm-prompt choice #t #f no-execute (cons menu path)))
             ((keymapp choice)
              (if (symbol? choice)
                  (set! choice (indirect-function choice)))
              (tmm-prompt choice #f #f no-execute (cons menu path)))
             (choice
              (if chosen-string
                  (if no-execute
                      choice
                      (begin
                        (*last-command-event* chosen-string)
                        (call-interactively choice)))
                  choice))
             (else #f))))))

    (define (tmm-add-shortcuts list)
      "Add shortcuts to cars of elements of the list.
Takes a list of lists with a string as car, returns list with
shortcuts added to these cars.
Stores a list of all the shortcuts in the free variable `tmm-short-cuts'."
      (parameterize ((*tmm-next-shortcut-digit* 48))
        (mapcar tmm-add-one-shortcut (reverse list))))

    (define (tmm--shorten-space-width str)
      "Shorten the width between the menu entry and the keybinding by 2 spaces."
      (let* ((start (next-single-property-change 0 'display str))
             (n (string-length str))
             (end (previous-single-property-change n 'display str))
             (curr-width (and start
                              (plist-get (get-display-property start 'space str)
                                         ':width))))
        (when curr-width
          (put-text-property start end 'display
                             (list 'space ':width (- curr-width 2)) str))
        str))

    (define (tmm-add-one-shortcut elt)
      ;; GNU Emacs's `tmm-add-one-shortcut` (`tmm.el:298`)
      ;; uses the free vars *tmm-next-shortcut-digit* and *tmm-short-cuts*.
      (cond
       ((eq? (cddr elt) 'ignore)
        (cons (concat " " (make-string (string-length (*tmm-mid-prompt*)) #\-)
                      (car elt))
              (cdr elt)))
       (else
        (let* ((str (car elt))
               (paren (string-search "(" str))
               (char #f)
               (pos #f))
          (catch 'done
              (lambda ()
                (let loop ((word 0) (search 0))
                  (let ((m (and (or (not (*tmm-shortcut-words*))
                                    (< word (*tmm-shortcut-words*)))
                                (string-match "\\w+" str search))))
                    (if (and m (not (and paren (> m paren))))
                        (begin
                          (set! pos m)
                          (when (or (= m 0)
                                    (/= (aref str (- m 1)) 46))
                            (let ((styles (if (pair? (*tmm-shortcut-style*))
                                              (*tmm-shortcut-style*)
                                              (list (*tmm-shortcut-style*)))))
                              (for-each
                               (lambda (shortcut-style)
                                 (let ((c (%tmm-case shortcut-style (aref str m))))
                                   (unless (memq c (*tmm-short-cuts*))
                                     (set! char c)
                                     (throw 'done c))))
                               styles)))
                          (loop (+ word 1) (match-end 0)))
                        #f))))
              (lambda (key value) (set! char value)))
            ;; A nil value for pos means that the shortcut is not inside
            ;; the string of the menu entry.
            (unless char
              (set! pos #f)
              (let loop ((digit (*tmm-next-shortcut-digit*)))
                (when (<= digit 57)
                  (*tmm-next-shortcut-digit* (+ digit 1))
                  (if (not (memq digit (*tmm-short-cuts*)))
                      (set! char digit)
                      (loop (+ digit 1))))))
          (when char
            (*tmm-short-cuts* (cons char (*tmm-short-cuts*))))
          (cons
           (if (*tmm-shortcut-inside-entry*)
               (if char
                   (if pos
                       ;; A character inside the menu entry.
                       (let ((res (copy-sequence str)))
                         (string-set! res pos (integer->char char))
                         (add-text-properties pos (+ pos 1)
                                              '(face highlight) res)
                         res)
                       ;; A fallback digit character: place it in front.
                       (tmm--shorten-space-width
                        (concat (propertize (char-to-string char) 'face 'highlight)
                                " " str)))
                   (make-string 2 #\space))
               (concat (if char
                           (concat (char-to-string char) (*tmm-mid-prompt*))
                           (make-string (+ 1 (string-length (*tmm-mid-prompt*)))
                                        #\space))
                       str))
           (cdr elt))))))

    (define-command (tmm-clear-self-insert-and-exit)
      "Clear the minibuffer contents then self insert and exit."
      (interactive)
      (delete-minibuffer-contents)
      (self-insert-and-exit))

    ;; This returns the old map.
    (define (tmm-define-keys minibuffer)
      (let ((map (make-sparse-keymap))
            (old (current-local-map)))
        (suppress-keymap map #t)
        (for-each
         (lambda (c)
           (if (pair? (*tmm-shortcut-style*))
               (define-key map (vector c) 'tmm-shortcut)
               ;; only one kind of letters are shortcuts, so map both
               ;; upcase and downcase input to the same
               (begin
                 (define-key map
                   (vector (char->integer (char-downcase (integer->char c))))
                   'tmm-shortcut)
                 (define-key map
                   (vector (char->integer (char-upcase (integer->char c))))
                   'tmm-shortcut))))
         (*tmm-short-cuts*))
        (when minibuffer
          (define-key map (vector 'pageup) 'tmm-goto-completions)
          (define-key map (vector 'prior) 'tmm-goto-completions)
          (define-key map (kbd "M-v") 'tmm-goto-completions)
          (define-key map (kbd "C-n") 'next-history-element)
          (define-key map (kbd "C-p") 'previous-history-element)
          ;; Previous menu shortcut (see `tmm-prompt`).
          (define-key map (kbd "^") 'tmm-clear-self-insert-and-exit))
        (use-local-map (if old
                           (make-composed-keymap (list map old))
                           map))
        old))

    (define (tmm-completion-delete-prompt . rest)
      (let ((buf (if (pair? rest) (car rest) (get-buffer "*Completions*"))))
        (with-current-buffer buf
          (goto-char (point-min))
          (let* (;; First candidate: first string with mouse-face
                 (p0 (point))
                 (menu-start-1 (or (and (get-text-property p0 'mouse-face) p0)
                                   (next-single-char-property-change p0 'mouse-face)))
                 ;; Second candidate: an inactive menu item with tmm-inactive face
                 (tps-result (save-excursion
                               (text-property-search-forward
                                'face 'tmm-inactive #t)))
                 (menu-start-2 (and tps-result (prop-match-beginning tps-result))))
            (if (and (%tmm-nil? menu-start-1) (%tmm-nil? menu-start-2))
                #f
                (let ((end (cond ((and menu-start-1 menu-start-2)
                                  (min menu-start-1 menu-start-2))
                                 (menu-start-1 menu-start-1)
                                 (else menu-start-2))))
                  (delete-region p0 end)))))))

    (define (tmm-remove-inactive-mouse-face)
      "Remove the mouse-face property from inactive menu items."
      (let ((inactive-string
             (concat " " (make-string (string-length (*tmm-mid-prompt*)) #\-))))
        (parameterize ((*inhibit-read-only* #t))
          (save-excursion
            (goto-char (point-min))
            (let loop ()
              (unless (eobp)
                (let ((next (next-single-char-property-change (point) 'mouse-face)))
                  (let ((next (if (or (not next) (<= next (point)))
                                  (point-max)
                                  next)))
                    (when (looking-at inactive-string)
                      (remove-text-properties (point) next '(mouse-face nil))
                      (add-text-properties (point) next '(face tmm-inactive)))
                    (goto-char next)
                    (loop))))))))
      (set-buffer-modified-p #f))

    (define (tmm--completion-setup-hook . rest)
      ;; Emacs runs this with no arguments and `standard-output` bound to
      ;; the completions buffer; this tree's completion hook receives the
      ;; buffer as its argument instead.
      (let ((buf (if (pair? rest) (car rest) (get-buffer "*Completions*"))))
        (unless (*tmm-c-prompt*)
          (error "No active menu entries"))
        (or (*tmm-completion-prompt*)
            (tmm-completion-delete-prompt buf))
        (with-current-buffer buf
          (tmm-remove-inactive-mouse-face)
          (when (*tmm-completion-prompt*)
            (let ((window (get-buffer-window)))
              (parameterize ((*inhibit-read-only* #t))
                (goto-char (point-min))
                (insert
                 (if (*tmm-shortcut-inside-entry*)
                     (format (*tmm-completion-prompt*)
                             (concat (propertize "highlighted" 'face 'highlight)
                                     " character"))
                     (format (*tmm-completion-prompt*)
                             (concat "character right before '"
                                     (*tmm-mid-prompt*) "' "))))
                (when window
                  ;; Try to show everything just inserted and preserve height
                  ;; of *Completions* window.
                  (fit-window-to-buffer window #f #f #f #f #t))))))))

    (define-command (tmm-shortcut)
      "Choose the shortcut that the user typed."
      (interactive)
      (let ((c (*last-command-event*))
            (s #f))
        (if (symbol? (*tmm-shortcut-style*))
            (set! c (%tmm-case (*tmm-shortcut-style*) c)))
        (if (memq c (*tmm-short-cuts*))
            (if (string=? (buffer-name) "*Completions*")
                (begin
                  (goto-char (point-min))
                  (re-search-forward
                   (concat "\\(^\\|[ \t]\\)" (char-to-string c)
                           (or (*tmm-mid-prompt*) "")))
                  (choose-completion))
                ;; In minibuffer
                (begin
                  (delete-region (minibuffer-prompt-end) (point-max))
                  (for-each
                   (lambda (elt)
                     (let ((str (car elt))
                           (index 0))
                       (when (*tmm-shortcut-inside-entry*)
                         (if (get-char-property 0 'face str)
                             (set! index 0)
                             (let ((next (next-single-char-property-change
                                          0 'face str)))
                               (set! index (if (or (not next)
                                                   (= (string-length str) next))
                                               0
                                               next)))))
                       (if (= (aref str index) c)
                           (set! s str))))
                   (*tmm-km-list*))
                  (when s (insert s))
                  (exit-minibuffer))))))

    (define-command (tmm-goto-completions)
      "Jump to the completions buffer."
      (interactive)
      (minibuffer-completion-help)
      (*tmm-c-prompt*
       (buffer-substring (minibuffer-prompt-end) (point-max)))
      ;; Clear minibuffer old contents before using *Completions* buffer for
      ;; selection.
      (delete-minibuffer-contents)
      (switch-to-buffer-other-window "*Completions*")
      (search-forward (*tmm-c-prompt*))
      (search-backward (*tmm-c-prompt*)))

    (define (tmm-get-keymap elt . rest)
      "Prepend (DOCSTRING EVENT BINDING) to free variable `tmm-km-list'.
The values are deduced from the argument ELT, that should be an
element of keymap, an `x-popup-menu' argument, or an element of
`x-popup-menu' argument (when IN-X-MENU is not-nil).
This function adds the element only if it is not already present.
It uses the free variable `tmm-table-undef' to keep undefined keys."
      (let ((in-x-menu (and (pair? rest) (car rest)))
            (km #f) (str #f) (plist #f) (filter #f) (visible #f) (enable #f)
            (event (car elt)))
        (set! elt (cdr elt))
        (if (eq? elt 'undefined)
            (*tmm-table-undef* (cons (cons event #f) (*tmm-table-undef*)))
            (begin
              (unless (assoc event (*tmm-table-undef*))
                (cond
                 ((or (functionp elt) (keymapp elt))
                  (set! km elt))
                 ((or (keymapp (cdr-safe elt)) (functionp (cdr-safe elt)))
                  (set! km (cdr elt))
                  (when (string? (car elt)) (set! str (car elt))))
                 ((or (keymapp (cdr-safe (cdr-safe elt)))
                      (functionp (cdr-safe (cdr-safe elt))))
                  (set! km (cddr elt))
                  (when (string? (car elt)) (set! str (car elt))))
                 ((eq? (car-safe elt) 'menu-item)
                  ;; (menu-item TITLE COMMAND KEY ...)
                  (set! plist (cdr-safe (cdr-safe (cdr-safe elt))))
                  (when (pair? (car-safe plist))
                    (set! plist (cdr-safe plist)))
                  (set! km (nth 2 elt))
                  (set! str (%tmm-eval (nth 1 elt)))
                  (set! filter (plist-get plist ':filter))
                  (when filter
                    (let ((f (if (symbol? filter)
                                 (indirect-function filter)
                                 filter)))
                      (if (procedure? f)
                          (set! km (f km))
                          (set! km #f))))
                  (set! visible (plist-get plist ':visible))
                  (when visible
                    (set! km (if (%tmm-eval visible) km #f)))
                  (set! enable (plist-get plist ':enable))
                  (when enable
                    (set! km (if (%tmm-eval enable) km 'ignore))))
                 ((or (keymapp (cdr-safe (cdr-safe (cdr-safe elt))))
                      (functionp (cdr-safe (cdr-safe (cdr-safe elt)))))
                  ;; New style of easy-menu
                  (set! km (cdr (cddr elt)))
                  (when (string? (car elt)) (set! str (car elt))))
                 ((string? event)       ; x-popup or x-popup element
                  (set! str event)
                  (set! event #f)
                  (set! km (if (or in-x-menu (string? (car-safe elt)))
                               elt
                               (cons 'keymap elt)))))
                (unless (or (eq? km 'ignore) (%tmm-nil? str))
                  (let ((binding (where-is-internal km #f #t)))
                    (when (%tmm-nonnil binding)
                      (set! binding (key-description binding))
                      ;; Try to align the keybindings.
                      (let* ((window (get-buffer-window "*Completions*"))
                             (colwidth
                              (min 30
                                   (- (quotient
                                       (if window
                                           (window-body-width window)
                                           (frame-width (selected-frame)))
                                       2)
                                      10)))
                             (nspaces (max 2 (- colwidth
                                                (string-width str)
                                                (string-width binding)))))
                        (set! str
                              (concat str
                                      (propertize (make-string nspaces #\space)
                                                  'display
                                                  (list 'space ':width nspaces))
                                      binding)))))))
              (when (and km (string? km))
                (set! str km))
              ;; Verify that the command is enabled;
              ;; if not, don't mention it.
              (when (and km (symbolp km) (get km 'menu-enable))
                (set! km (if (%tmm-eval (get km 'menu-enable)) km 'ignore)))
              (when (and (%tmm-nonnil km) (%tmm-nonnil str)
                         (not (assoc str (*tmm-km-list*))))
                (*tmm-km-list*
                 (cons (cons str (cons event km)) (*tmm-km-list*))))))))

    ;; `tmm-menubar` is the text-mode menu `menu-bar-open` dispatches to
    ;; on a terminal; menu-bar.scm cannot import this library (this one
    ;; imports menu-bar.scm for the keymap), so the seam it declares is
    ;; installed here as tmm loads.
    (*tmm-menubar-function* tmm-menubar)

    ;; `;;;###autoload (define-key global-map "\M-`" 'tmm-menubar)`
    (define-key *default-keymap* (kbd "M-`") 'tmm-menubar)
      ))
