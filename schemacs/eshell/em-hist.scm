(define-library (schemacs eshell em-hist)
  ;; GNU Emacs's `lisp/eshell/em-hist.el' in file order.
  ;;
  ;; Named departures:
  ;;   * Options are starred `define-custom' parameters, read by calling;
  ;;     hooks keep Emacs's unstarred names.  The two history input-filter
  ;;     functions are defined just before their option (their default is
  ;;     the procedure; a Scheme option cannot hold a not-yet-defined
  ;;     procedure).
  ;;   * Buffer-local variables Emacs `make-local-variable's or declares
  ;;     `defvar-local' are parameter + accessor pairs:
  ;;     `eshell-history-ring', `eshell-history-index',
  ;;     `eshell-save-history-index', `eshell-hist--new-items',
  ;;     `eshell-history-file-name', `eshell-history-size',
  ;;     `eshell--stored-incomplete-input',
  ;;     `eshell--history-isearch-message-overlay',
  ;;     `eshell-rebind-keys-alist'.
  ;;   * `eshell-matching-input-from-input-string' and
  ;;     `eshell--force-history-isearch' are plain variables.
  ;;   * History lookup of `eshell/history' is registered in esh-util's
  ;;     alias-function registry with module `eshell-hist'.
  ;;   * The Isearch integration (`eshell--isearch-setup' and the
  ;;     `eshell-history-isearch-*' functions) is not carried: this tree's
  ;;     isearch is a command-level loop, not Emacs's `isearch-mode' with
  ;;     `isearch-mode-hook' and the search-function variables.  The four
  ;;     `eshell-isearch-*' commands are carried as ordinary incremental
  ;;     searches; the history-search state functions signal by name.
  ;;   * `eshell-hist-parse-modifier' calls em-pred's
  ;;     `eshell-parse-modifiers' through the seam
  ;;     `*eshell-parse-modifiers-function*' (em-pred is not ported yet).
  ;;   * `eshell-history-substitution' and `eshell-history-reference' test
  ;;     `eshell-using-module' and call the em-pred modifiers only when
  ;;     that module is listed.
  ;;   * `display-completion-list' takes the common prefix string here (the
  ;;     tree's port of it), so `eshell-list-history' passes PREFIX rather
  ;;     than Emacs's `completion-hilit-commonality' call.

  (import
    (scheme base)
    (only (guile) catch throw while)
    (only (schemacs custom)
          define-custom defgroup custom-set-default)
    (only (schemacs core syntax-macros) when-e unless-e cond-e dolist prog1)
    (only (schemacs core byte-run) make-obsolete-variable)
    (only (schemacs core subr-x) string-blank-p)
    (only (schemacs core seq) seq-subseq)
    (only (schemacs core ring)
          make-ring ring-p ring-empty-p ring-length ring-ref ring-insert
          ring-insert-at-beginning ring-remove ring-member)
    (only (schemacs core cl-macs) cl-assert)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs data) string-to-number stringp)
    (only (schemacs fns)
          concat %length %substring nth nreverse nconc mapcar mapconcat
          string-equal substring-no-properties identity)
    (only (schemacs subr)
          with-temp-buffer subst-char-in-string ignore string-prefix-p
          add-hook remove-hook delq copy-tree)
    (only (schemacs cmds) forward-char delete-char)
    (only (schemacs editfns)
          point point-min point-max goto-char insert insert-and-inherit
          delete-region buffer-substring buffer-substring-no-properties
          buffer-string format format-message message line-beginning-position
          forward-line save-excursion save-restriction narrow-to-region widen
          subst-char-in-region)
    (only (schemacs search)
          string-match string-match-p match-string match-end re-search-backward
          search-backward replace-match regexp-quote save-match-data)
    (only (schemacs textprop) get-text-property)
    (only (schemacs marker) markerp marker-position)
    (only (schemacs buffer)
          current-buffer with-current-buffer buffer-list buffer-live-p
          buffer-name buffer-local-value set-buffer-local-value!
          set-buffer local-variable-p call-with-buffer-local
          *case-fold-search*)
    (only (schemacs fileio)
          expand-file-name file-readable-p file-writable-p)
    (only (schemacs files)
          file-truename insert-file-contents write-region y-or-n-p
          *kill-emacs-query-functions* *kill-emacs-hook*)
    (only (schemacs env) getenv)
    (only (schemacs character) kbd)
    (only (schemacs keyboard)
          read-key-event *unread-command-events*)
    (only (schemacs keymap)
          defvar-keymap keymap-set keymap-by-name)
    (only (schemacs command) define-command)
    (only (schemacs simple) *last-command*)
    (only (schemacs frame) selected-window minibuffer-window-active-p)
    (only (schemacs window)
          current-window-configuration set-window-configuration)
    (only (schemacs minibuffer) display-completion-list)
    (only (schemacs help) with-output-to-temp-buffer)
    (only (schemacs xdisp) redisplay-frames!)
    (only (schemacs isearch) isearch)
    (only (schemacs pcomplete)
          pcomplete-actual-arg *pcomplete-stub*
          set!pcomplete-last-completion-raw *pcomplete-try-first-hook*)
    (only (schemacs eshell esh-util)
          eshell-under-windows-p eshell-regexp-arg
          eshell-register-alias-function! eshell-with-private-file-modes)
    (only (schemacs eshell esh-io)
          eshell-buffered-print eshell-with-buffered-print)
    (only (schemacs eshell esh-opt) eshell-eval-using-options)
    (only (schemacs eshell esh-arg) eshell-parse-arguments)
    (only (schemacs eshell esh-module) eshell-using-module)
    (only (schemacs eshell esh-mode)
          eshell-last-output-end eshell-last-input-start eshell-last-input-end
          eshell-mode-variable *eshell-non-interactive-p*
          *eshell-directory-name* eshell-exit-hook
          eshell-input-filter-functions)
    (only (schemacs eshell em-rebind)
          *eshell-rebind-keys-alist* eshell-rebind-keys-alist
          set!eshell-rebind-keys-alist)
    (only (schemacs eshell eshell)
          *eshell-add-input-to-history-function*
          *eshell--save-history-function*))

  (export
   eshell-hist-load-hook eshell-hist-unload-hook
   *eshell-history-file-name* eshell-history-file-name
   set!eshell-history-file-name
   *eshell-history-size* eshell-history-size set!eshell-history-size
   *eshell-hist-ignoredups* *eshell-save-history-on-exit*
   *eshell-history-append* *eshell-input-filter*
   *eshell-history-isearch*
   *eshell-hist-match-partial* *eshell-hist-move-to-end*
   *eshell-hist-event-designator* *eshell-hist-word-designator*
   *eshell-hist-modifier* *eshell-hist-rebind-keys-alist*
   eshell-hist--update-keymap
   *eshell-history-ring* eshell-history-ring set!eshell-history-ring
   *eshell-history-index* eshell-history-index set!eshell-history-index
   eshell-matching-input-from-input-string
   *eshell-save-history-index* eshell-save-history-index
   set!eshell-save-history-index
   *eshell-hist--new-items* eshell-hist--new-items
   set!eshell-hist--new-items
   *eshell--history-isearch-message-overlay*
   eshell--history-isearch-message-overlay
   set!eshell--history-isearch-message-overlay
   *eshell--stored-incomplete-input* eshell--stored-incomplete-input
   set!eshell--stored-incomplete-input
   eshell--force-history-isearch
   eshell-hist-mode-map eshell-hist-mode
   eshell-input-filter-default eshell-input-filter-initial-space
   eshell-hist-initialize eshell--save-history eshell-save-some-history
   eshell/history eshell-put-history eshell-get-history
   eshell-goto-history eshell-add-input-to-history
   eshell-add-to-history eshell-read-history eshell-write-history
   eshell-list-history eshell-hist-word-reference
   eshell-hist-parse-arguments eshell-expand-history-references
   eshell-complete-history-reference eshell-history-substitution
   eshell-history-reference eshell-hist-parse-event-designator
   eshell-hist-parse-word-designator eshell-hist-parse-modifier
   *eshell-parse-modifiers-function*
   eshell-get-next-from-history eshell-search-arg eshell-search-start
   eshell-previous-input-string eshell-previous-input eshell-next-input
   eshell-previous-matching-input-string
   eshell-previous-matching-input-string-position
   eshell-previous-matching-input eshell-next-matching-input
   eshell-previous-matching-input-from-input
   eshell-next-matching-input-from-input
   eshell--isearch-setup eshell-history-isearch-end
   eshell-history-isearch-search eshell-history-isearch-message
   eshell-history-isearch-wrap eshell-history-isearch-push-state
   eshell-isearch-backward eshell-isearch-forward
   eshell-isearch-backward-regexp eshell-isearch-forward-regexp
   eshell-hist-unload-function)

  (begin

    (define (%nil? x)
      (or (not x) (null? x)))

    (define (%non-nil? x)
      (and x (not (null? x)) #t))

    (define (%pos x)
      (if (markerp x) (marker-position x) x))

    (defgroup eshell-hist ()
      "This module provides command history management."
      :tag "History list management"
      :group 'eshell-module)

    (define-custom eshell-hist-load-hook '()
      "A list of functions to call when loading `eshell-hist'."
      :version "24.1"
      :type 'hook)

    (define-custom eshell-hist-unload-hook
      (list (lambda ()
              (remove-hook *kill-emacs-hook* eshell-save-some-history)))
      "A hook that gets run when `eshell-hist' is unloaded."
      :type 'hook)

    (make-obsolete-variable 'eshell-hist-unload-hook #f "30.1")

    (define-custom *eshell-history-file-name*
      (expand-file-name "history" (*eshell-directory-name*))
      "If non-nil, name of the file to read/write input history.
See also `eshell-read-history' and `eshell-write-history'.
If it is nil, Eshell will use the value of HISTFILE."
      :type '(choice (const :tag "Use HISTFILE" nil)
                     file))

    (define-custom *eshell-history-size* 128
      "Size of the input history ring.  If nil, use envvar HISTSIZE."
      :type '(choice (const :tag "Use HISTSIZE" nil)
                     integer))

    (define-custom *eshell-hist-ignoredups* #f
      "If non-nil, don't add input matching the last on the input ring.
The value `erase' mirrors the \"erasedups\" value of HISTCONTROL
in bash, and any other non-nil value mirrors the \"ignoredups\"
value."
      :type '(choice (const :tag "Don't ignore anything" nil)
                     (const :tag "Ignore consecutive duplicates" t)
                     (const :tag "Only keep last duplicate" erase)))

    (define-custom *eshell-save-history-on-exit* #t
      "Determine if history should be automatically saved.
History is always preserved after sanely exiting an Eshell buffer.
However, when Emacs is being shut down, this variable determines
whether to prompt the user.
If set to nil, it means never save history on termination of Emacs.
If set to `ask', ask if any Eshell buffers are open at exit time.
If set to t, history will always be saved, silently."
      :type '(choice (const :tag "Never" nil)
                     (const :tag "Ask" ask)
                     (const :tag "Always save" t)))

    (define-custom *eshell-history-append* #f
      "If non-nil, append new entries to the history file when saving history."
      :type '(choice (const :tag "Overwrite history file" nil)
                     (const :tag "Append new entries to file" t))
      :version "30.1")

    ;; The input filters are defined before their option: in Emacs the
    ;; defcustom precedes the defuns, but a Scheme option's standard
    ;; expression is evaluated when the declaration runs, so the two
    ;; procedures must exist here first (a named placement departure).
    (define (eshell-input-filter-default input)
      "Do not add blank input to input history.
Returns non-nil if INPUT is blank."
      (not (string-blank-p input)))

    (define (eshell-input-filter-initial-space input)
      "Do not add input beginning with empty space to history.
Returns nil if INPUT is prepended by blank space, otherwise non-nil."
      (not (string-match-p "\\`\\s-+" input)))

    (define-custom *eshell-input-filter* eshell-input-filter-default
      "Predicate for filtering additions to input history.
Takes one argument, the input.  If non-nil, the input may be saved on
the input history list.  Default is to save anything that isn't all
whitespace."
      :type '(radio (function-item eshell-input-filter-default)
                    (function-item eshell-input-filter-initial-space)
                    (function :tag "Other function"))
      :risky #t)

    (define-custom *eshell-history-isearch* #f
      "If non-nil, Isearch searches in Eshell input history.
If t, usual Isearch keys like \\[isearch-forward] in Eshell search only
in the input history.  If `dwim', Isearch commands search in the input
history when point is at the command line after the last prompt.  The
value nil (the default) means to search in the current Eshell buffer."
      :type '(choice (const :tag "Don't search in input history" nil)
                     (const :tag "Search history when point is on command line" dwim)
                     (const :tag "Always search in input history" t))
      :version "31.1")

    (define (eshell-hist--update-keymap symbol value)
      "Update `eshell-hist-mode-map' for `eshell-hist-match-partial'."
      (when (and (memq symbol
                       '(eshell-hist-match-partial
                         *eshell-hist-match-partial*))
                 (keymap-by-name 'eshell-hist-mode-map))
        (let ((map (keymap-by-name 'eshell-hist-mode-map)))
          (dolist (keyb
                   (if (%non-nil? value)
                       (list
                        (cons "M-p" 'eshell-previous-matching-input-from-input)
                        (cons "M-n" 'eshell-next-matching-input-from-input)
                        (cons "C-c M-p" 'eshell-previous-input)
                        (cons "C-c M-n" 'eshell-next-input))
                       (list
                        (cons "M-p" 'eshell-previous-input)
                        (cons "M-n" 'eshell-next-input)
                        (cons "C-c M-p" 'eshell-previous-matching-input-from-input)
                        (cons "C-c M-n" 'eshell-next-matching-input-from-input))))
            (keymap-set map (car keyb) (cdr keyb)))))
      (custom-set-default symbol value))

    (define-custom *eshell-hist-match-partial* #t
      "If non-nil, movement through history is constrained by current input.
Otherwise, typing \\`M-p' and \\`M-n' will always go to the next history
element, regardless of any text on the command line.  In that case,
\\`C-c M-r' and \\`C-c M-s' still offer that functionality."
      :type 'boolean
      :set (lambda (symbol value)
             (eshell-hist--update-keymap symbol value)))

    (define-custom *eshell-hist-move-to-end* #t
      "If non-nil, move to the end of the buffer before cycling history."
      :type 'boolean)

    (define-custom *eshell-hist-event-designator*
      "^!\\(!\\|-?[0-9]+\\|\\??[^:^$%*?]+\\??\\|#\\)"
      "The regexp used to identifier history event designators."
      :type 'regexp)

    (define-custom *eshell-hist-word-designator*
      "^:?\\([0-9]+\\|[$^%*]\\)?\\(-[0-9]*\\|[$^%*]\\)?"
      "The regexp used to identify history word designators."
      :type 'regexp)

    (define-custom *eshell-hist-modifier*
      "^\\(:\\([hretpqx&g]\\|s/\\([^/]*\\)/\\([^/]*\\)/\\)\\)*"
      "The regexp used to identity history modifiers."
      :type 'regexp)

    (define-custom *eshell-hist-rebind-keys-alist*
      (list (cons (kbd "C-p") 'eshell-previous-input)
            (cons (kbd "C-n") 'eshell-next-input)
            (cons (kbd "C-<up>") 'eshell-previous-input)
            (cons (kbd "C-<down>") 'eshell-next-input)
            (cons (kbd "C-r") 'eshell-isearch-backward)
            (cons (kbd "C-s") 'eshell-isearch-forward)
            (cons (kbd "M-r") 'eshell-previous-matching-input)
            (cons (kbd "M-s") 'eshell-next-matching-input)
            (cons (kbd "M-p") 'eshell-previous-matching-input-from-input)
            (cons (kbd "M-n") 'eshell-next-matching-input-from-input)
            (cons (kbd "<up>") 'eshell-previous-matching-input-from-input)
            (cons (kbd "<down>") 'eshell-next-matching-input-from-input))
      "History keys to bind differently if point is in input text."
      :type '(repeat (cons (vector :tag "Keys to bind"
                                   (repeat :inline t sexp))
                           (function :tag "Command"))))

    ;;----------------------------------------------------------------
    ;; Internal Variables
    ;;----------------------------------------------------------------

    (define *eshell-history-ring* (make-parameter #f))
    (define (eshell-history-ring . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-history-ring
                            (*eshell-history-ring*))))
    (define (set!eshell-history-ring value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-history-ring value)))

    (define *eshell-history-index* (make-parameter #f))
    (define (eshell-history-index . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-history-index
                            (*eshell-history-index*))))
    (define (set!eshell-history-index value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-history-index value)))

    (define *eshell-save-history-index* (make-parameter #f))
    (define (eshell-save-history-index . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-save-history-index
                            (*eshell-save-history-index*))))
    (define (set!eshell-save-history-index value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-save-history-index value)))

    (define *eshell-hist--new-items* (make-parameter #f))
    (define (eshell-hist--new-items . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-hist--new-items
                            (*eshell-hist--new-items*))))
    (define (set!eshell-hist--new-items value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-hist--new-items value)))

    (define *eshell--history-isearch-message-overlay* (make-parameter #f))
    (define (eshell--history-isearch-message-overlay . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value
         buffer 'eshell--history-isearch-message-overlay
         (*eshell--history-isearch-message-overlay*))))
    (define (set!eshell--history-isearch-message-overlay value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value!
         buffer 'eshell--history-isearch-message-overlay value)))

    (define *eshell--stored-incomplete-input* (make-parameter #f))
    (define (eshell--stored-incomplete-input . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell--stored-incomplete-input
                            (*eshell--stored-incomplete-input*))))
    (define (set!eshell--stored-incomplete-input value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell--stored-incomplete-input
                                 value)))

    (define eshell-matching-input-from-input-string
      "The input string `eshell-previous-matching-input-from-input' matches.")
    (set! eshell-matching-input-from-input-string
      eshell-matching-input-from-input-string)

    (define eshell--force-history-isearch #f)
    (set! eshell--force-history-isearch eshell--force-history-isearch)

    (define *eshell-history-file-name-accessor-tmp* #f)

    (define (eshell-history-file-name . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-history-file-name
                            (*eshell-history-file-name*))))
    (define (set!eshell-history-file-name value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-history-file-name value)))

    (define (eshell-history-size . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-history-size
                            (*eshell-history-size*))))
    (define (set!eshell-history-size value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-history-size value)))

    (defvar-keymap eshell-hist-mode-map
      "<up>"     'eshell-previous-matching-input-from-input
      "<down>"   'eshell-next-matching-input-from-input
      "C-<up>"   'eshell-previous-input
      "C-<down>" 'eshell-next-input
      "M-r"      'eshell-isearch-backward-regexp
      "C-c M-r"  'eshell-previous-matching-input-from-input
      "C-c M-s"  'eshell-next-matching-input-from-input
      "C-c C-l"  'eshell-list-history
      "C-c C-x"  'eshell-get-next-from-history)

    ;; Update `eshell-hist-mode-map' for `eshell-hist-match-partial'.
    (eshell-hist--update-keymap '*eshell-hist-match-partial*
                                (*eshell-hist-match-partial*))

    ;;----------------------------------------------------------------
    ;; Functions
    ;;----------------------------------------------------------------

    (define-minor-mode eshell-hist-mode
      "Minor mode for the eshell-hist module.

\\{eshell-hist-mode-map}"
      :keymap eshell-hist-mode-map)

    (define (eshell-hist-initialize)
      "Initialize the history management code for one Eshell buffer."
      (when (eshell-using-module 'eshell-cmpl)
        (add-hook *pcomplete-try-first-hook*
                  eshell-complete-history-reference #f #t))

      (if (and (eshell-using-module 'eshell-rebind)
               (not (*eshell-non-interactive-p*)))
          (let ((rebind-alist (eshell-rebind-keys-alist)))
            (set!eshell-rebind-keys-alist
             (append rebind-alist (*eshell-hist-rebind-keys-alist*))))
          (eshell-hist-mode))
      ;; Emacs adds `eshell--isearch-setup' to `isearch-mode-hook' here;
      ;; this tree's isearch has no such hook (named gap).

      (unless (eshell-history-size)
        (let* ((hsize (getenv "HISTSIZE"))
               (n (and (string? hsize) (string-to-number hsize))))
          (set!eshell-history-size
           (if (and (integer? n) (> n 0)) n 128))))

      (unless (eshell-history-file-name)
        (set!eshell-history-file-name (getenv "HISTFILE")))

      (set!eshell-hist--new-items 0)
      (set!eshell-history-ring #f)
      (when (eshell-history-file-name)
        (eshell-read-history #f #t))

      (unless (eshell-history-ring)
        (set!eshell-history-ring (make-ring (eshell-history-size))))

      (add-hook eshell-exit-hook eshell--save-history #f #t)
      (add-hook *kill-emacs-query-functions* eshell-save-some-history)
      (add-hook eshell-input-filter-functions eshell-add-to-history #f #t))

    (define (eshell--save-history)
      "Save the history for current Eshell buffer."
      (eshell-write-history #f (*eshell-history-append*)))

    (define (eshell-save-some-history)
      "Save the history for any open Eshell buffers."
      (dolist (buf (buffer-list))
        (when (buffer-live-p buf)
          (with-current-buffer buf
            (if (and (eshell-mode-variable)
                     (eshell-history-file-name)
                     (*eshell-save-history-on-exit*)
                     (or (eq? (*eshell-save-history-on-exit*) #t)
                         (y-or-n-p
                          (format-message
                           "Save input history for Eshell buffer `%s'? "
                           (buffer-name buf)))))
                (eshell--save-history)))))
      #t)

    (define (eshell/history . args)
      "List in help buffer the buffer's input history."
      (eshell-eval-using-options
       "history" args
       '((#\r "read" #f read-history
              "clear current history list and read from history file to it")
         (#\w "write" #f write-history
              "write current history list to history file")
         (#\a "append" #f append-history
              "append new history in current buffer to history file")
         (#\h "help" #f #f "display this usage message")
         :usage "[n] [-rwa [filename]]"
         :post-usage
"When Eshell is started, history is read from `eshell-history-file-name'.
This is also the location where history info will be saved by this command,
unless a different file is specified on the command line.")
       (if (or (not (ring-p (eshell-history-ring)))
               (ring-empty-p (eshell-history-ring)))
           (error "No history")
           #f)
       (let ((length #f)
             (file #f))
         (when (and (pair? args) (string-match "^[0-9]+$" (car args)))
           (set! length (min (string-to-number (car args))
                             (ring-length (eshell-history-ring))))
           (set! args (cdr args)))
         (when (and length (or read-history write-history append-history))
           (error "history: extra arguments"))
         (when (and (pair? args) (stringp (car args)))
           (set! file (car args))
           (set! args (cdr args)))
         (cond
          (read-history (eshell-read-history file))
          (write-history (eshell-write-history file))
          (append-history (eshell-write-history file #t))
          (else
           (let* ((index (- (or length
                                (ring-length (eshell-history-ring)))
                            1))
                  (ref (- (ring-length (eshell-history-ring)) index)))
             ;; We have to build up a list ourselves from the ring vector.
             (eshell-with-buffered-print
              (while (>= index 0)
                (eshell-buffered-print
                 (format "%5d  %s\n" ref (eshell-get-history index)))
                (set! index (- index 1))
                (set! ref (+ ref 1))))))))
       #f))

    (define (eshell-put-history input . rest)
      "Put a new input line into the history ring."
      (let ((ring (if (pair? rest) (car rest) (eshell-history-ring)))
            (at-beginning (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (if at-beginning
            (ring-insert-at-beginning ring input)
            (ring-insert ring input))))

    (define (eshell-get-history index . rest)
      "Get an input line from the history ring."
      (let ((ring (if (pair? rest) (car rest) (eshell-history-ring))))
        (ring-ref ring index)))

    (define (eshell-goto-history pos)
      "Replace command line with the element at POS of history ring.
Also update `eshell-history-index'.  As a special case, if POS is nil
and `eshell--stored-incomplete-input' is a non-empty string, restore the
saved input."
      (when (not (%non-nil? (eshell-history-index)))
        (set!eshell--stored-incomplete-input
         (buffer-substring-no-properties
          (%pos (eshell-last-output-end)) (point-max))))
      (set!eshell-history-index pos)
      ;; Can't use kill-region as it sets this-command
      (delete-region (%pos (eshell-last-output-end)) (point-max))
      (if (and (%non-nil? pos)
               (ring-p (eshell-history-ring))
               (not (ring-empty-p (eshell-history-ring))))
          (insert-and-inherit (eshell-get-history pos))
          (when (and (string? (eshell--stored-incomplete-input))
                     (> (%length (eshell--stored-incomplete-input)) 0))
            (insert-and-inherit (eshell--stored-incomplete-input)))))

    (define (eshell-add-input-to-history input)
      "Add the string INPUT to the history ring.
Input is entered into the input history ring, if the value of
variable `eshell-input-filter' returns non-nil when called on the
input."
      (when (and ((*eshell-input-filter*) input)
                 (cond
                  ((%nil? (*eshell-hist-ignoredups*)) #t)
                  ((eq? (*eshell-hist-ignoredups*) 'erase)
                   (let loop ()
                     (let ((old-index
                            (ring-member (eshell-history-ring) input)))
                       (unless (eqv? old-index #f)
                         (ring-remove (eshell-history-ring) old-index)
                         (loop))))
                   #t)
                  (else
                   (or (ring-empty-p (eshell-history-ring))
                       (not (string-equal (eshell-get-history 0) input))))))
        (set!eshell-hist--new-items
         (min (eshell-history-size) (+ 1 (eshell-hist--new-items))))
        (eshell-put-history input))
      (set!eshell-save-history-index (eshell-history-index))
      (set!eshell-history-index #f))

    (define (eshell-add-to-history)
      "Add last Eshell command to the history ring.
The command is entered into the input history ring, if the value of
variable `eshell-input-filter' returns non-nil when called on the
command."
      (when (> (- (%pos (eshell-last-input-end)) 1)
               (%pos (eshell-last-input-start)))
        (let ((input (buffer-substring
                      (%pos (eshell-last-input-start))
                      (- (%pos (eshell-last-input-end)) 1))))
          (eshell-add-input-to-history input))))

    (define (eshell-read-history . rest)
      "Sets the buffer's `eshell-history-ring' from a history file.
The name of the file is given by the variable
`eshell-history-file-name'.  The history ring is of size
`eshell-history-size', regardless of file size.  If
`eshell-history-file-name' is nil this function does nothing.

If the optional argument SILENT is non-nil, we say nothing about a
failure to read the history file.

This function is useful for major mode commands and mode hooks.

The structure of the history file should be one input command per
line, with the most recent command last.  See also
`eshell-hist-ignoredups' and `eshell-write-history'."
      (let ((filename (if (pair? rest) (car rest) #f))
            (silent (if (and (pair? rest) (pair? (cdr rest)))
                        (cadr rest)
                        #f)))
        (let ((file (or filename (eshell-history-file-name))))
          (cond
           ((or (not file) (equal? file ""))
            #f)
           ((not (file-readable-p file))
            (or silent
                (message "Cannot read history file %s" file)))
           (else
            (let* ((count 0)
                   (size (eshell-history-size))
                   (ring (make-ring size))
                   (ignore-dups (*eshell-hist-ignoredups*)))
              (with-temp-buffer
                (insert-file-contents file)
                ;; Watch for those date stamps in history files!
                (goto-char (point-max))
                (while (and (< count size)
                            (re-search-backward
                             "^[ \t]*\\([^#\n].*\\)[ \t]*$" #f #t))
                  (let ((history (match-string 1)))
                    (when (or (ring-empty-p ring)
                              (%nil? ignore-dups)
                              (and (not (string-equal
                                         (ring-ref ring
                                                   (- (ring-length ring) 1))
                                         history))
                                   (not (and (eq? ignore-dups 'erase)
                                             (ring-member ring history)))))
                      (ring-insert-at-beginning
                       ring
                       (subst-char-in-string
                        (integer->char 127) #\newline history))
                      (set! count (+ count 1))))))
              (set!eshell-history-ring ring)
              (set!eshell-history-index #f)
              (set!eshell-hist--new-items 0)))))))

    (define (eshell-write-history . rest)
      "Writes the buffer's `eshell-history-ring' to a history file.
If the optional argument FILENAME is nil, the value of
`eshell-history-file-name' is used.  This function does nothing
if the value resolves to nil.

If the optional argument APPEND is non-nil, then append new
history items to the history file.  Otherwise, overwrite the
contents of the file with `eshell-history-ring' (so long as it is
not empty).

Useful within process sentinels.

See also `eshell-read-history'."
      (let* ((filename (if (pair? rest) (car rest) #f))
             (append (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (file (or filename (eshell-history-file-name)))
             (resolved-file (if (string? file) (file-truename file) #f)))
        (cond
         ((or (not file)
              (equal? file "")
              (not (ring-p (eshell-history-ring)))
              (ring-empty-p (eshell-history-ring))
              (and append (= (eshell-hist--new-items) 0)))
          #f)
         ((not (file-writable-p resolved-file))
          (message "Cannot write history file %s" resolved-file))
         (else
          (let* ((ring (eshell-history-ring))
                 (index (if append
                            (eshell-hist--new-items)
                            (ring-length ring))))
            ;; Write it all out into a buffer first.  Much faster, but
            ;; messier, than writing it one line at a time.
            (with-temp-buffer
              (while (> index 0)
                (set! index (- index 1))
                (let ((start (point)))
                  ;; Remove properties before inserting, to avoid trouble
                  ;; with read-only strings (Bug#28700).
                  (insert (substring-no-properties (ring-ref ring index))
                          #\newline)
                  (subst-char-in-region
                   start (- (point) 1) #\newline (integer->char 127))))
              (eshell-with-private-file-modes
               (write-region (point-min) (point-max) resolved-file append
                             'no-message)))
            (set!eshell-hist--new-items 0))))))

    (define-command (eshell-list-history)
      "List in help buffer the buffer's input history."
      (interactive)
      (let ((prefix #f) (prelen #f))
        (save-excursion
          (if (re-search-backward "!\\(.+\\)"
                                  (line-beginning-position) #t)
              (begin
                (set! prefix (match-string 1))
                (set! prelen (%length prefix)))))
        (if (or (not (ring-p (eshell-history-ring)))
                (ring-empty-p (eshell-history-ring)))
            (message "No history")
            (let ((history '())
                  (history-buffer " *Input History*")
                  (index (- (ring-length (eshell-history-ring)) 1))
                  (conf (current-window-configuration)))
              ;; We have to build up a list ourselves from the ring vector.
              (while (>= index 0)
                (let ((hist (eshell-get-history index)))
                  (if (or (not prefix)
                          (and (>= (%length hist) prelen)
                               (string=? (%substring hist 0 prelen) prefix)))
                      (set! history (cons hist history))))
                (set! index (- index 1)))
              ;; Change "completion" to "history reference"
              ;; to make the display accurate.
              (with-output-to-temp-buffer history-buffer
                (display-completion-list history (or prefix ""))
                (set-buffer history-buffer)
                (forward-line 3)
                (while (search-backward "completion" #f 'move)
                  (replace-match "history reference")))
              (redisplay-frames!)
              (message "Hit space to flush")
              (let ((ch (read-key-event -1)))
                (if (or (eqv? ch 32) (eqv? ch #\space))
                    (set-window-configuration conf)
                    (*unread-command-events*
                     (cons ch (*unread-command-events*)))))))))

    (define (eshell-hist-word-reference ref)
      "Return the word designator index referred to by REF."
      (cond
       ((string-match "^[0-9]+$" ref)
        (string-to-number ref))
       ((string=? "^" ref) 1)
       ((string=? "$" ref) #f)
       ((string=? "%" ref)
        (error "`%%' history word designator not yet implemented"))
       (else #f)))

    (define (eshell-hist-parse-arguments . rest)
      "Parse current command arguments in a history-code-friendly way."
      (let* ((b (if (pair? rest) (car rest) #f))
             (e (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (end (or e (point)))
             (beg (or b (save-excursion (line-beginning-position))))
             (posb (list #t))
             (pose (list #t))
             (textargs (list #t))
             (hist #f)
             (args #f))
        (let ((incomplete
               (catch 'eshell-incomplete
                 (lambda ()
                   (set! args (eshell-parse-arguments beg end))
                   #f)
                 (lambda (key val) val))))
          (if (not (%non-nil? incomplete))
              (begin
                (save-excursion
                  (goto-char beg)
                  (while (< (point) end)
                    (if (get-text-property (point) 'arg-begin)
                        (set! posb (nconc posb (list (point)))))
                    (if (get-text-property (point) 'arg-end)
                        (set! pose
                              (nconc pose
                                     (list (if (= (+ 1 (point)) end)
                                               (+ 1 (point))
                                               (point))))))
                    (forward-char))
                  (set! posb (cdr posb))
                  (set! pose (cdr pose))
                  (cl-assert (= (%length posb) (%length args)))
                  (cl-assert (<= (%length posb) (%length pose))))
                (set! hist (buffer-substring-no-properties beg end))
                (let ((bb posb) (ee pose))
                  (while (pair? bb)
                    (set! textargs
                          (nconc textargs
                                 (list (%substring
                                        hist
                                        (- (car bb) beg)
                                        (- (car ee) beg)))))
                    (set! bb (cdr bb))
                    (set! ee (cdr ee))))
                (set! textargs (cdr textargs))
                (cl-assert (= (%length textargs) (%length args)))
                (list textargs posb pose))
              #f))))

    (define (eshell-expand-history-references beg end)
      "Parse and expand any history references in current input."
      (let ((result (eshell-hist-parse-arguments beg end))
            (full-line (buffer-substring-no-properties beg end)))
        (when-e result
          (let ((textargs (nreverse (nth 0 result)))
                (posb (nreverse (nth 1 result)))
                (pose (nreverse (nth 2 result)))
                (full-line-subst (eshell-history-substitution full-line)))
            (save-excursion
              (if full-line-subst
                  ;; Found a ^foo^bar substitution
                  (begin
                    (goto-char beg)
                    (insert-and-inherit full-line-subst)
                    (delete-char (- end beg)))
                  ;; Try to expand other substitutions
                  (while (pair? textargs)
                    (let ((str (eshell-history-reference (car textargs))))
                      (unless (eq? str (car textargs))
                        (goto-char (car posb))
                        (insert-and-inherit str)
                        (delete-char (- (car pose) (car posb)))))
                    (set! textargs (cdr textargs))
                    (set! posb (cdr posb))
                    (set! pose (cdr pose)))))))))

    (define (eshell-complete-history-reference)
      "Complete a history reference, by completing the event designator."
      (let ((arg (pcomplete-actual-arg)))
        (if (string-match "\\`![^:^$*%]*\\'" arg)
            (begin
              (*pcomplete-stub* (substring arg 1))
              (set!pcomplete-last-completion-raw #t)
              (throw 'pcomplete-completions
                     (let ((history '())
                           (index (- (ring-length (eshell-history-ring)) 1))
                           (stublen (%length (*pcomplete-stub*))))
                       ;; We have to build up a list ourselves from the ring
                       ;; vector.
                       (while (>= index 0)
                         (let ((hist (eshell-get-history index)))
                           (if (and (>= (%length hist) stublen)
                                    (string=? (%substring hist 0 stublen)
                                              (*pcomplete-stub*))
                                    (string-match
                                     "^\\([^:^$*% \t\n]+\\)" hist))
                               (set! history
                                     (cons (match-string 1 hist) history))))
                         (set! index (- index 1)))
                       (let ((fhist (list #t)))
                         ;; uniquify the list, but preserve the order
                         (while (pair? history)
                           (unless (member (car history) fhist)
                             (set! fhist (nconc fhist (list (car history)))))
                           (set! history (cdr history)))
                         (cdr fhist)))))
            #f)))

    (define (eshell-history-substitution line)
      "Expand quick hist substitutions formatted as ^foo^bar^.
Returns nil if string does not match quick substitution format,
and acts like !!:s/foo/bar/ otherwise."
      ;; `^string1^string2^'
      ;;      Quick Substitution.  Repeat the last command, replacing
      ;;      STRING1 with STRING2.  Equivalent to `!!:s/string1/string2/'
      (if (and (eshell-using-module 'eshell-pred)
               (string-match
                "^\\^\\([^^]+\\)\\^\\([^^]+\\)\\(?:\\^\\(.*\\)\\)?$"
                line))
          ;; Save trailing match as `eshell-history-reference' runs string-match.
          (let ((matched-end (or (match-string 3 line) "")))
            (concat
             (eshell-history-reference
              (format "!!:s/%s/%s/"
                      (match-string 1 line)
                      (match-string 2 line)))
             matched-end))
          #f))

    (define (eshell-history-reference reference)
      "Expand directory stack REFERENCE.
The syntax used here was taken from the Bash info manual.
Returns the resultant reference, or the same string REFERENCE if none
matched."
      ;; `!'
      ;;      Start a history substitution, except when followed by a
      ;;      space, tab, the end of the line, = or (.
      (if (not (string-match "^![^ \t\n=(]" reference))
          reference
          (begin
            (set!eshell-history-index #f)
            (let ((event (eshell-hist-parse-event-designator reference)))
              (unless event
                (error "Could not find history event `%s'" reference))
              (set!eshell-history-index (car event))
              (set! reference (%substring reference (cdr event)))
              (set! event (eshell-get-history (eshell-history-index)))
              (if (not (string-match "^[:^$*%]" reference))
                  event
                  (let ((word (eshell-hist-parse-word-designator
                               event reference)))
                    (unless word
                      (error "Unable to honor word designator `%s'" reference))
                    (unless (string-match "^[:^$*%][[$^*%0-9-]" reference)
                      (set-cdr! word 0))
                    (set! event (car word))
                    (set! reference (%substring reference (cdr word)))
                    (if (not (and (eshell-using-module 'eshell-pred)
                                  (string-match "^:" reference)))
                        event
                        (eshell-hist-parse-modifier event reference))))))))

    (define (eshell-hist-parse-event-designator reference)
      "Parse a history event designator beginning in REFERENCE."
      (let* ((index (string-match (*eshell-hist-event-designator*) reference))
             (end (and index (match-end 0))))
        (unless index
          (error "Invalid history event designator `%s'" reference))
        (let* ((event (match-string 1 reference))
               (pos
                (cond
                 ((string=? event "!") (ring-length (eshell-history-ring)))
                 ((string=? event "#") (error "!# not yet implemented"))
                 ((string-match "^-?[0-9]+$" event)
                  (let ((num (string-to-number event)))
                    (if (>= num 0)
                        (- (ring-length (eshell-history-ring)) num)
                        (- (abs num) 1))))
                 ((string-match "^\\(\\??\\)\\([^?]+\\)\\??$" event)
                  (let ((pref (if (> (%length (match-string 1 event)) 0)
                                  ""
                                  "^"))
                        (str (match-string 2 event)))
                    (save-match-data
                      (eshell-previous-matching-input-string-position
                       (concat pref (regexp-quote str)) 1))))
                 (else
                  (error "Failed to parse event designator `%s'" event)))))
          (and pos (cons pos end)))))

    (define (eshell-hist-parse-word-designator hist reference)
      "Parse a history word designator beginning for HIST in REFERENCE."
      (let* ((index (string-match (*eshell-hist-word-designator*) reference))
             (end (and index (match-end 0))))
        (unless (memv (string-ref reference 0)
                      (list #\: #\^ #\$ #\* #\%))
          (error "Invalid history word designator `%s'" reference))
        (let ((nth (match-string 1 reference))
              (mth (match-string 2 reference))
              (here (point))
              (textargs #f))
          (insert hist)
          (set! textargs (car (eshell-hist-parse-arguments here (point))))
          (delete-region here (point))
          (if (string=? nth "*")
              (if mth
                  (error "Invalid history word designator `%s'"
                         reference)
                  (begin
                    (set! nth 1)
                    (set! mth "-$"))))
          (if (not mth)
              (if nth
                  (set! mth nth)
                  (begin (set! nth 0) (set! mth "$")))
              (if (string=? mth "-")
                  (set! mth (- (%length textargs) 2))
                  (if (string=? mth "*")
                      (set! mth "$")
                      (if (not (and (> (%length mth) 1)
                                    (char=? (string-ref mth 0) #\-)))
                          (error "Invalid history word designator `%s'"
                                 reference)
                          (set! mth (%substring mth 1))))))
          (unless (number? nth)
            (set! nth (eshell-hist-word-reference nth)))
          (unless (number? mth)
            (set! mth (eshell-hist-word-reference mth)))
          (cons (mapconcat identity (seq-subseq textargs nth (+ mth 1)) " ")
                end))))

    (define *eshell-parse-modifiers-function*
      (make-parameter
       (lambda ()
         (error "eshell-parse-modifiers is not ported (em-pred)"))))

    (define (eshell-hist-parse-modifier hist reference)
      "Parse a history modifier beginning for HIST in REFERENCE."
      (cl-assert (eshell-using-module 'em-pred))
      (let ((here (point)))
        (insert reference)
        (prog1
            (save-restriction
              (narrow-to-region here (point))
              (goto-char (point-min))
              (let ((modifiers (cdr ((*eshell-parse-modifiers-function*)))))
                (dolist (mod modifiers)
                  (set! hist (car (mod (list hist)))))
                hist))
          (delete-region here (point)))))

    (define-command (eshell-get-next-from-history)
      "After fetching a line from input history, this fetches the next.
In other words, this recalls the input line after the line you
recalled last.  You can use this to repeat a sequence of input lines."
      (interactive)
      (if (eshell-save-history-index)
          (begin
            (set!eshell-history-index (+ 1 (eshell-save-history-index)))
            (eshell-next-input 1))
          (message "No previous history command")))

    (define (eshell-search-arg arg)
      ;; First make sure there is a ring and that we are after the process
      ;; mark
      (if (and (*eshell-hist-move-to-end*)
               (< (point) (%pos (eshell-last-output-end))))
          (goto-char (%pos (eshell-last-output-end))))
      (cond ((or (not (ring-p (eshell-history-ring)))
                 (ring-empty-p (eshell-history-ring)))
             (error "Empty input ring"))
            ((= arg 0)
             ;; arg of zero resets search from beginning, and uses arg of
             ;; 1
             (set!eshell-history-index #f)
             1)
            (else
             arg)))

    (define (eshell-search-start arg)
      "Index to start a directional search, starting at `eshell-history-index'."
      (if (eshell-history-index)
          ;; If a search is running, offset by 1 in direction of arg
          (modulo (+ (eshell-history-index) (if (> arg 0) 1 -1))
                  (ring-length (eshell-history-ring)))
          ;; For a new search, start from beginning or end, as appropriate
          (if (>= arg 0)
              0                               ; First elt for forward search
              ;; Last elt for backward search
              (- (ring-length (eshell-history-ring)) 1))))

    (define (eshell-previous-input-string arg)
      "Return the string ARG places along the input ring.
Moves relative to `eshell-history-index'."
      (eshell-get-history
       (if (eshell-history-index)
           (modulo (+ arg (eshell-history-index))
                   (ring-length (eshell-history-ring)))
           arg)))

    (define-command (eshell-previous-input arg)
      "Cycle backwards through input history."
      (interactive "*p")
      (eshell-previous-matching-input "." arg))

    (define-command (eshell-next-input arg)
      "Cycle forwards through input history."
      (interactive "*p")
      (eshell-previous-input (- arg)))

    (define (eshell-previous-matching-input-string regexp arg)
      "Return the string matching REGEXP ARG places along the input ring.
Moves relative to `eshell-history-index'."
      (let* ((pos (eshell-previous-matching-input-string-position regexp arg)))
        (if pos (eshell-get-history pos) #f)))

    (define (eshell-previous-matching-input-string-position regexp arg . rest)
      "Return the index matching REGEXP ARG places along the input ring.
Moves relative to START, or `eshell-history-index'."
      (let ((start (if (pair? rest) (car rest) #f)))
        (if (or (not (ring-p (eshell-history-ring)))
                (ring-empty-p (eshell-history-ring)))
            (error "No history"))
        (let* ((len (ring-length (eshell-history-ring)))
               (motion (if (> arg 0) 1 -1))
               (n (modulo (- (or start (eshell-search-start arg)) motion)
                          len))
               (tried-each-ring-item #f)
               (prev #f))
          (parameterize ((*case-fold-search* (eshell-under-windows-p)))
            ;; Do the whole search as many times as the argument says.
            (while (and (not (= arg 0)) (not tried-each-ring-item))
              ;; Step once.
              (set! prev n)
              (set! n (modulo (+ n motion) len))
              ;; If we haven't reached a match, step some more.
              (while (and (not tried-each-ring-item)
                          (not (string-match regexp (eshell-get-history n))))
                (set! n (modulo (+ n motion) len))
                ;; If we have gone all the way around in this search.
                (set! tried-each-ring-item (= n prev)))
              (set! arg (if (> arg 0) (- arg 1) (+ arg 1))))
            ;; Now that we know which ring element to use, if we found it,
            ;; return that.
            (if (string-match regexp (eshell-get-history n))
                n
                #f)))))

    (define-command (eshell-previous-matching-input regexp arg)
      "Search backwards through input history for match for REGEXP.
\\(Previous history elements are earlier commands.)
With prefix argument N, search for Nth previous match.
If N is negative, find the next or Nth next match."
      (interactive (eshell-regexp-arg "Previous input matching (regexp): "))
      (set! arg (eshell-search-arg arg))
      (if (> (%pos (eshell-last-output-end)) (point))
          (error "Point not located after prompt"))
      (let ((pos (eshell-previous-matching-input-string-position regexp arg)))
        ;; Has a match been found?
        (if (not pos)
            (error "Not found")
            (begin
              (eshell-goto-history pos)
              (unless (minibuffer-window-active-p (selected-window))
                (message "History item: %d"
                         (- (ring-length (eshell-history-ring)) pos)))))))

    (define-command (eshell-next-matching-input regexp arg)
      "Search forwards through input history for match for REGEXP.
\\(Later history elements are more recent commands.)
With prefix argument N, search for Nth following match.
If N is negative, find the previous or Nth previous match."
      (interactive (eshell-regexp-arg "Next input matching (regexp): "))
      (eshell-previous-matching-input regexp (- arg)))

    (define-command (eshell-previous-matching-input-from-input arg)
      "Search backwards through input history for match for current input.
\\(Previous history elements are earlier commands.)
With prefix argument N, search for Nth previous match.
If N is negative, search forwards for the -Nth following match."
      (interactive "p")
      (if (not (memq (*last-command*)
                     (list eshell-previous-matching-input-from-input
                           eshell-next-matching-input-from-input)))
          ;; Starting a new search
          (begin
            (set! eshell-matching-input-from-input-string
                  (buffer-substring (line-beginning-position) (point)))
            (set!eshell-history-index #f)))
      (eshell-previous-matching-input
       (concat "^" (regexp-quote eshell-matching-input-from-input-string))
       arg))

    (define-command (eshell-next-matching-input-from-input arg)
      "Search forwards through input history for match for current input.
\\(Following history elements are more recent commands.)
With prefix argument N, search for Nth following match.
If N is negative, search backwards for the -Nth previous match."
      (interactive "p")
      (eshell-previous-matching-input-from-input (- arg)))

    ;; Isearch: this tree's isearch is a command-level loop without
    ;; `isearch-mode-hook' or the search-function variables Emacs's
    ;; integration uses; the four commands are ordinary incremental
    ;; searches and the state functions signal by name (named gap).
    (define (eshell--isearch-setup)
      "Set up Isearch to search the input history.
Not carried: this tree's isearch has no `isearch-mode-hook' or
`isearch-search-fun-function'."
      (error "eshell history isearch is not carried: isearch-mode-hook is not ported"))

    (define (eshell-history-isearch-end)
      "Clean up after terminating history Isearch."
      (error "eshell history isearch is not carried"))

    (define (eshell-history-isearch-search)
      "Return search function for Isearch in input history."
      (error "eshell history isearch is not carried"))

    (define (eshell-history-isearch-message . args)
      "Display the input history search prompt."
      (error "eshell history isearch is not carried"))

    (define (eshell-history-isearch-wrap)
      "Wrap the input history search."
      (error "eshell history isearch is not carried"))

    (define (eshell-history-isearch-push-state)
      "Save a function restoring the state of input history search."
      (error "eshell history isearch is not carried"))

    (define-command (eshell-isearch-backward . rest)
      "Do incremental search backward through past commands."
      (interactive)
      (let ((invert (and (pair? rest) (car rest))))
        (if invert
            (isearch #t #f #f)
            (isearch #f #f #f))))

    (define-command (eshell-isearch-forward . rest)
      "Do incremental search forward through past commands."
      (interactive)
      (eshell-isearch-backward #t))

    (define-command (eshell-isearch-backward-regexp . rest)
      "Do incremental regexp search backward through past commands."
      (interactive)
      (let ((invert (and (pair? rest) (car rest))))
        (if invert
            (isearch #t #t #f)
            (isearch #f #t #f))))

    (define-command (eshell-isearch-forward-regexp . rest)
      "Do incremental search forward through past commands."
      (interactive)
      (eshell-isearch-backward-regexp #t))

    (define (eshell-hist-unload-function)
      (remove-hook *kill-emacs-query-functions* eshell-save-some-history))

    ;; Install the eshell.scm history seams and the alias command.
    (*eshell-add-input-to-history-function* eshell-add-input-to-history)
    (*eshell--save-history-function* eshell--save-history)
    (eshell-register-alias-function! "history" eshell/history 'eshell-hist)))
