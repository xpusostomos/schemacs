(define-library (schemacs term)
  ;; GNU Emacs's `lisp/term.el' in file order.
  ;;
  ;; Named departures:
  ;;   * Every Emacs `defvar`/`defvar-local` that term-mode makes
  ;;     buffer-local is a starred parameter (its global default) plus a
  ;;     `term-NAME` / `set!term-NAME` buffer-local accessor pair, using
  ;;     `buffer-local-value` / `set-buffer-local-value!`.
  ;;   * Emacs `defcustom`s are starred `define-custom` parameters; the
  ;;     three hooks keep their unstarred names (`define-custom`s whose
  ;;     type is hook).
  ;;   * `buffer-display-table`/`standard-display-table` tables are not
  ;;     carried by this tree's renderer, so `term-display-table` is
  ;;     defined but the mode's assignment is a named no-op.
  ;;   * `add-function` on `(local 'filter-buffer-substring-function)`
  ;;     and `(local 'window-adjust-process-window-size-function)` is
  ;;     not carried (nadvice has no local place); the filter helper is
  ;;     still provided.
  ;;   * `coding-system-for-read 'binary` is bound via
  ;;     `*coding-system-for-read*` (`no-conversion`); `decode-coding-string`
  ;;     in the filter uses UTF-8 and converts code points to a string
  ;;     (this tree's decode-coding-string answers a u32vector).
  ;;   * `locale-coding-system` is the constant `utf-8`.
  ;;   * `term-read-noecho` uses `read-char-event` (the tree's read-char).
  ;;   * `system-type` values are the tree's.

  (import
    (scheme base)
    (scheme char)
    (only (guile)
          while call-with-current-continuation catch throw ash
          syntax-case syntax datum->syntax syntax->datum with-syntax
          current-module module-variable variable-bound? variable-ref
          resolve-module make-hash-table hashq-ref hashq-set! sort
          u32vector->list inexact->exact inexact->exact)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core syntax-macros) dolist)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs core derived) define-derived-mode)
    (only (schemacs core byte-run) make-obsolete-variable)
    (only (schemacs command)
          define-command current-prefix-arg uarg->integer
          called-interactively? prefix-numeric-value call-interactively
          *last-command-event* *quit-flag*)
    (only (schemacs eval) funcall)
    (only (schemacs fns)
          concat %length %substring copy-sequence nconc mapconcat identity
          nth nthcdr elt plist-get %assq %assoc string-lessp string-equal
          mapcar string-search)
    (only (schemacs env) getenv)
    (only (schemacs startup) system-type)
    (only (schemacs version) emacs-version)
    (only (schemacs data) aref)
    (only (guile) delq)
    (only (schemacs subr) car-safe)
    (only (schemacs data) string-to-number number-to-string)
    (only (schemacs character)
          event-basic-type event-modifiers event-convert-list kbd)
    (only (schemacs buffer)
          erase-buffer *case-fold-search* major-mode
          current-buffer with-current-buffer get-buffer get-buffer-create
          buffer-name buffer-live-p buffer-modified-p buffer-file-name
          buffer-local-value set-buffer-local-value!
          current-local-map use-local-map
          *inhibit-read-only* buffer-read-only? set!buffer-read-only
          set-buffer-modified-p buffer-modified-tick local-variable-p
          generate-new-buffer-name buffer-list set-buffer)
    (only (schemacs editfns)
          system-name user-login-name propertize point point-marker point-min point-max goto-char insert
          insert-char insert-before-markers char-after char-before
          preceding-char following-char buffer-substring
          buffer-substring-no-properties delete-region delete-and-extract-region
          buffer-string line-beginning-position line-end-position
          bolp eolp bobp eobp forward-line
          save-excursion save-restriction widen narrow-to-region
          message format with-demoted-errors)
    (only (schemacs cmds)
          forward-char backward-char delete-char self-insert-command
          beginning-of-line end-of-line)
    (only (schemacs search)
          re-search-forward re-search-backward looking-at looking-back
          match-beginning match-end match-string match-string-no-properties
          search-forward search-backward replace-match save-match-data
          string-match regexp-quote)
    (only (schemacs syntax)
          skip-chars-forward char-syntax string-to-syntax)
    (only (schemacs simple)
          kill-region filter-buffer-substring deactivate-mark current-kill
          *this-command* *last-command* buffer-disable-undo
          read-only-mode-hook push-mark fundamental-mode)
    (only (schemacs indentc) current-column move-to-column vertical-motion)
    (only (schemacs frame) recenter)
    (only (schemacs subr)
          run-hooks run-hook-with-args run-hook-with-args-until-success
          add-hook remove-hook error-message-string user-error
          string-prefix-p split-string with-temp-buffer)
    (only (schemacs core subr-x) string-join)
    (only (schemacs dispnew) sleep-for ding beep)
    (only (schemacs keyboard) sit-for)
    (only (schemacs core timer) run-at-time)
    (only (schemacs core byte-run) make-obsolete)
    (only (schemacs character) char-to-string)
    (only (schemacs data) mod)
    (only (schemacs textmodes paragraphs) forward-paragraph *paragraph-start*)
    (only (schemacs files) kill-buffer y-or-n-p)
    (only (schemacs simple) push-mark)
    (only (schemacs window)
          window-max-chars-per-line window-normalize-window
          window-screen-lines get-buffer-window
          switch-to-buffer pop-to-buffer-same-window
          current-window-configuration set-window-configuration
          display-buffer)
    (only (schemacs frame)
          window-body-height window-body-width selected-window next-window
          window-minibuffer-p set-window-start set-window-point window-point
          window-fringes window-start selected-frame window-list
          window-buffer minibuffer-window *pre-command-hook* *post-command-hook*)
    (only (schemacs xdisp) pos-visible-in-window-p)
    (only (schemacs faces) defface face-foreground face-background)
    (only (schemacs menu-bar) frame-or-buffer-changed-p)
    (only (schemacs core easymenu) easy-menu-define easy-menu-change)
    (only (schemacs core derived) match-buffers)
    (only (schemacs keymap)
          make-keymap make-sparse-keymap define-key lookup-key
          set-keymap-parent current-global-map define-keymap defvar-keymap
          key-parse keymap-unset keymap-set)
    (only (schemacs symbol-props) put get)
    (only (schemacs keyboard)
          *unread-command-events* this-command-keys
          this-command-keys-vector read-key-sequence read-key-sequence-vector
          key-binding read-char-event *last-nonmenu-event*
          *last-read-event*)
    (only (schemacs marker)
          make-marker copy-marker set-marker marker-position marker-buffer
          markerp)
    (only (schemacs textprop)
          put-text-property add-text-properties next-single-property-change)
    (only (schemacs process)
          get-buffer-process process-mark set-process-mark process-filter
          set-process-filter process-sentinel set-process-sentinel
          process-buffer set-process-buffer process-name process-status
          process-type process-contact accept-process-output
          process-send-string process-send-eof start-process
          delete-process interrupt-process kill-process quit-process
          stop-process continue-process *process-connection-type*
          *process-environment*)
    (only (schemacs callproc) call-process shell-file-name shell-command-switch)
    (only (schemacs auth-source) read-passwd)
    (only (schemacs files) read-file-name)
    (only (schemacs files)
          find-file-noselect write-region insert-file-contents
          file-exists-p file-writable-p expand-file-name
          get-file-buffer save-buffer default-directory cd
          make-directory delete-directory copy-directory
          directory-files-recursively null-device
          temporary-file-directory file-relative-name
          abbreviate-file-name)
    (only (schemacs fileio)
          file-directory-p file-readable-p file-newer-than-file-p
          substitute-in-file-name file-name-directory
          file-name-nondirectory file-name-as-directory
          directory-file-name file-name-absolute-p set-file-modes)
    (only (schemacs diredc) file-name-completion file-name-all-completions)
    (only (schemacs core ring)
          make-ring ring-insert ring-insert-at-beginning ring-ref ring-length
          ring-empty-p ring-p)
    (only (schemacs ansi-color)
          ansi-color--code-as-hex *ansi-color-bold-is-bright*)
    (only (schemacs ansi-osc) ansi-osc-handlers)
    (only (schemacs comint)
          *comint-password-prompt-regexp*)
    (only (schemacs ehelp) with-electric-help)
    (only (schemacs shell)
          explicit-shell-file-name split-string-shell-command)
    (only (schemacs menu) x-popup-menu)
    (only (guile) make-symbol)
    (only (schemacs minibuffer)
          read-shell-command read-from-minibuffer
          minibuffer-history-search-history read-buffer
          format-prompt choose-completion display-completion-list
          assoc-string)
    (only (schemacs coding)
          *coding-system-for-read* decode-coding-string)
    (only (schemacs xdisp) force-mode-line-update pos-visible-in-window-p
          redisplay-frames! *menu-bar-update-hook* overlay-arrow-string
          overlay-arrow-position)
    (only (schemacs print) princ)
    (only (schemacs subr) listify-key-sequence)
    (only (schemacs window) save-selected-window)
    (only (schemacs frame) select-window)
    (only (schemacs mouse) mouse-event-p mouse-set-point *mouse-leave-buffer-hook*)
    (only (schemacs select) gui-get-primary-selection)
    (only (schemacs help)
          with-output-to-temp-buffer substitute-command-keys)
    (only (schemacs subr) event-start posn-window)
    (only (schemacs keymap) current-global-map))

  ;; Placeholder export list: all of term's public API.
  (export
   term-protocol-version term-mode term term-char-mode term-line-mode
   term-mode-map term-raw-map term-raw-escape-map term-pager-break-map
   term-escape-char set!term-escape-char term-set-escape-char
   term-term-name set!term-term-name
   ansi-term make-term term-exec
   term-emulate-terminal term-sentinel term-handle-exit term-send-input
   term-send-raw term-send-raw-meta term-send-raw-string term-send-string
   term-send-region term-send-invisible term-watch-for-password-prompt
   term-kill-output term-show-output term-show-maximum-output
   term-interrupt-subjob term-kill-subjob term-quit-subjob term-stop-subjob
   term-continue-subjob term-kill-input term-delchar-or-maybe-eof
   term-send-eof term-bol term-skip-prompt term-after-pmark-p
   term-simple-send term-copy-old-input term-get-old-input-default
   term-previous-input term-next-input term-previous-matching-input
   term-next-matching-input term-previous-matching-input-from-input
   term-next-matching-input-from-input term-backward-matching-input
   term-forward-matching-input term-next-prompt term-previous-prompt
   term-dynamic-complete term-dynamic-complete-filename
   term-dynamic-complete-as-filename term-replace-by-expanded-filename
   term-dynamic-list-filename-completions term-dynamic-list-completions
   term-dynamic-list-input-ring term-read-input-ring term-write-input-ring
   term-replace-by-expanded-history term-magic-space
   term-source-default term-check-source term-get-source term-extract-string
   term-proc-query term-handle-ansi-terminal-messages
   term-handle-ansi-escape term-handle-colors-array
   term--handle-colors-list term-command-hook term-display-line
   term-display-buffer-line term-goto-home term-goto term-pager-toggle
   term-pager-line term-pager-page term-pager-bob term-pager-eob
   term-pager-back-line term-pager-back-page term-pager-discard
   term-pager-disable term-pager-enable term-pager-help term-pager-continue
   term-reset-size term-reset-terminal term-update-mode-line
   term-check-proc term--update-term-menu term--filter-buffer-substring
   term--remove-fake-newlines term--unwrap-visible-long-lines
   term--last-line term--reset-scroll-region term-set-scroll-region
   term-switch-to-alternate-sub-buffer term-down term-handle-scroll
   term-erase-in-line term-erase-in-display term-delete-chars
   term-insert-spaces term-delete-lines term-insert-lines term-unwrap-line
   term-start-output-log term-stop-output-log term-generate-db-directory
   term-exec-1 term-ansi-reset term-ansi-make-term term-directory term-word
   term-match-partial-filename term-arguments term-args term-delim-arg
   term-within-quotes term-how-many-region term-horizontal-column
   term-buffer-vertical-motion term-vertical-motion term-start-line-column
   term-current-column term-move-to-column term-move-columns
   term-insert-char term-current-row term-adjust-current-row-cache
   term-terminal-pos term-handle-deferred-scroll term-process-mark
   term-set-goto-process-mark term-goto-process-mark-maybe
   term-source-default term-check-source serial-term serial-read-name
   serial-read-speed serial-speed serial-port-is-file-p serial-supported-or-barf
   serial-nice-speed-history serial-update-speed-menu serial-update-config-menu
   term-mode-hook term-exec-hook term-load-hook
   *term-input-autoexpand* *term-input-ignoredups*
   *term-input-ring-file-name* *term-char-mode-buffer-read-only*
   *term-set-terminal-size* *term-char-mode-point-at-process-mark*
   *term-scroll-to-bottom-on-output* *term-scroll-snap-to-bottom*
   *term-scroll-show-maximum-output* *term-suppress-hard-newline*
   *term-clear-full-screen-programs* *term-eol-on-send*
   *term-buffer-maximum-size* *term-bind-function-keys*
   *term-input-chunk-size* *term-completion-autolist*
   *term-completion-addsuffix* *term-completion-recexact*
   *term-completion-fignore*
   term-input-ring-size term-last-input-match term-ptyp term-osc-handlers
   term-height set!term-height term-width set!term-width
   term-vertical-motion-function set!term-vertical-motion-function
   term-current-face set!term-current-face term-prompt-regexp
   set!term-prompt-regexp term-home-marker set!term-home-marker
   term-scroll-start set!term-scroll-start term-scroll-end set!term-scroll-end
   term-ansi-current-bold set!term-ansi-current-bold
   term-ansi-current-color set!term-ansi-current-color term-ansi-current-bg-color
   term-input-autoexpand set!term-input-autoexpand
   term-input-ring term-input-ring-index set!term-input-ring-index
   term-line-mode-buffer-read-only)

  (begin

    (define-syntax %defvar-local
      (lambda (stx)
        (syntax-case stx ()
          ((_ name init)
           (let* ((n (syntax->datum #'name))
                  (sn (string->symbol (string-append "*" (symbol->string n) "*")))
                  (setn (string->symbol (string-append "set!" (symbol->string n)))))
             (with-syntax ((star (datum->syntax #'name sn))
                           (setter (datum->syntax #'name setn)))
               #'(begin
                   (define star (make-parameter init))
                   (define (name)
                     (buffer-local-value (current-buffer) 'name (star)))
                   (define (setter v)
                     (set-buffer-local-value! (current-buffer) 'name v)))))))))

    (define-syntax %defaccessor
      (lambda (stx)
        (syntax-case stx ()
          ((_ name)
           (let* ((n (syntax->datum #'name))
                  (sn (string->symbol (string-append "*" (symbol->string n) "*")))
                  (setn (string->symbol (string-append "set!" (symbol->string n)))))
             (with-syntax ((star (datum->syntax #'name sn))
                           (setter (datum->syntax #'name setn)))
               #'(begin
                   (define (name)
                     (buffer-local-value (current-buffer) 'name (star)))
                   (define (setter v)
                     (set-buffer-local-value! (current-buffer) 'name v)))))))))

    (define (%term-pos x)
      (if (markerp x) (marker-position x) x))

    (defgroup term ()
      "General command interpreter in a window."
      :group 'processes)

    (define term-protocol-version "0.96")
    (define term-termcap-format "%s%s:li#%d:co#%d:cl=\\E[H\\E[J:cd=\\E[J:bs:am:xn:cm=\\E[%%i%%d;%%dH:nd=\\E[C:up=\\E[A:ce=\\E[K:ho=\\E[H:pt:al=\\E[L:dl=\\E[M:DL=\\E[%%dM:AL=\\E[%%dL:cs=\\E[%%i%%d;%%dr:sf=^J:NR:te=\\E[47l:ti=\\E[47h:dc=\\E[P:DC=\\E[%%dP:IC=\\E[%%d@:im=\\E[4h:ei=\\E[4l:mi::mb=\\E[5m:mh=\\E[2m:ZR=\\E[23m:ZH=\\E[3m:so=\\E[7m:se=\\E[m:us=\\E[4m:ue=\\E[m:md=\\E[1m:mr=\\E[7m:me=\\E[m:UP=\\E[%%dA:DO=\\E[%%dB:LE=\\E[%%dD:RI=\\E[%%dC:kl=\\EOD:kd=\\EOB:kr=\\EOC:ku=\\EOA:kN=\\E[6~:kP=\\E[5~:@7=\\E[4~:kh=\\E[1~:mk=\\E[8m:cb=\\E[1K:op=\\E[39;49m:Co#256:pa#32767:AB=\\E[48;5;%%dm:AF=\\E[38;5;%%dm:cr=^M:bl=^G:do=^J:le=^H:ta=^I:se=\\E[27m:ue=\\E[24m:kb=^?:kD=^[[3~:sc=\\E7:rc=\\E8:r1=\\Ec:RA=\\E[?7l:SA=\\E[?7h:")


    (define-syntax term-in-char-mode
      (syntax-rules ()
        ((_) (eq? (current-local-map) term-raw-map))))
    (define-syntax term-in-line-mode
      (syntax-rules ()
        ((_) (not (term-in-char-mode)))))
    (define-syntax term-pager-enabled
      (syntax-rules ()
        ((_) (term-pager-count))))
    (define-syntax term-handling-pager
      (syntax-rules ()
        ((_) (term-pager-old-local-map))))
    (define-syntax term-using-alternate-sub-buffer
      (syntax-rules ()
        ((_) (term-saved-home-marker))))

    ;;----------------------------------------------------------------
    ;; Buffer-local variables
    ;;----------------------------------------------------------------

    (%defvar-local term-input-ring-size 32)
    (%defvar-local term-height #f)
    (%defvar-local term-width #f)
    (%defvar-local term-home-marker #f)
    (%defvar-local term-saved-home-marker #f)
    (%defvar-local term-start-line-column-value 0)
    (%defvar-local term-current-column-value 0)
    (%defvar-local term-current-row-value 0)
    (%defvar-local term-insert-mode #f)
    (%defvar-local term-vertical-motion-function #f)
    (%defvar-local term-auto-margins #t)
    (%defvar-local term-do-line-wrapping #f)
    (%defvar-local term-kill-echo-list #f)
    (%defvar-local term-terminal-undecoded-bytes #f)
    (%defvar-local term-current-face 'term)
    (%defvar-local term-scroll-start 0)
    (%defvar-local term-scroll-end #f)
    (%defvar-local term-pager-count #f)
    (%defvar-local term-saved-cursor #f)
    (%defvar-local term-command-function #f)
    (%defvar-local term-log-buffer #f)
    (%defvar-local term-scroll-with-delete #f)
    (%defvar-local term-pending-delete-marker #f)
    (%defvar-local term-old-mode-map #f)
    (%defvar-local term-old-mode-line-format #f)
    (%defvar-local term-pager-old-local-map #f)
    (%defvar-local term-pager-old-filter #f)
    (%defvar-local term-line-mode-buffer-read-only #f)
    (%defvar-local term-prompt-regexp "^")
    (%defvar-local term-delimiter-argument-list '())
    (%defvar-local term-pending-frame #f)
    (%defvar-local term-get-old-input #f)
    (%defvar-local term-dynamic-complete-functions
                   '(term-replace-by-expanded-history term-dynamic-complete-filename))
    (%defvar-local term-input-filter #f)
    (%defvar-local term-input-filter-functions '())
    (%defvar-local term-input-sender #f)
    (%defvar-local term-input-ring #f)
    (%defvar-local term-last-input-start #f)
    (%defvar-local term-last-input-end #f)
    (%defvar-local term-input-ring-index #f)
    (%defvar-local term-matching-input-from-input-string "")
    (%defvar-local term-last-input-match "")
    (%defvar-local term-ptyp #t)
    (%defvar-local term-osc-handlers #f)
    (%defvar-local term-ansi-at-host #f)
    (%defvar-local term-ansi-at-dir #f)
    (%defvar-local term-ansi-at-user #f)
    (%defvar-local term-ansi-at-message #f)
    (%defvar-local term-ansi-at-save-user #f)
    (%defvar-local term-ansi-at-save-pwd #f)
    (%defvar-local term-ansi-at-save-anon #f)
    (%defvar-local term-ansi-current-bold #f)
    (%defvar-local term-ansi-current-faint #f)
    (%defvar-local term-ansi-current-italic #f)
    (%defvar-local term-ansi-current-underline #f)
    (%defvar-local term-ansi-current-slow-blink #f)
    (%defvar-local term-ansi-current-fast-blink #f)
    (%defvar-local term-ansi-current-color #f)
    (%defvar-local term-ansi-face-already-done #f)
    (%defvar-local term-ansi-current-bg-color #f)
    (%defvar-local term-ansi-current-reverse #f)
    (%defvar-local term-ansi-current-invisible #f)
    (%defvar-local term-goto-process-mark #t)
    (%defvar-local term--bash-needs-EMACS-status #f)
    (%defvar-local term-ansi-buffer-name #f)
    (%defvar-local term-ansi-default-program #f)
    (%defvar-local term-ansi-buffer-base-name #f)
    (%defvar-local term-file-name-prefix "")
    (%defvar-local term-escape-char #f)
    (%defvar-local term-term-name "eterm-color")
    (%defvar-local term--log--term--buffers-changed #f)
    (%defvar-local term-display-table #f)
    (%defvar-local term-pager-break-map #f)

    ;; Options (`defcustom`): starred parameters, read by calling.
    (define-custom *term-input-autoexpand* #f
      "If non-nil, expand input command history references on completion."
      :type '(choice (const nil) (const t) (const input) (const history))
      :group 'term)
    (define-custom *term-input-ignoredups* #f
      "If non-nil, don't add input matching the last on the input ring."
      :type 'boolean
      :group 'term)
    (define-custom *term-input-ring-file-name* #f
      "If non-nil, name of the file to read/write input history."
      :type 'boolean
      :group 'term)
    (define-custom *term-char-mode-buffer-read-only* #t
      "If non-nil, only the process filter may modify the buffer in char mode."
      :version "26.1"
      :type 'boolean
      :group 'term)
    (define-custom *term-set-terminal-size* #f
      "If non-nil, set the LINES and COLUMNS environment variables."
      :type 'boolean
      :version "28.1")
    (define-custom *term-char-mode-point-at-process-mark* #t
      "If non-nil, keep point at the process mark in char mode."
      :version "26.1"
      :type 'boolean
      :group 'term)
    (define-custom *term-scroll-to-bottom-on-output* #f
      "Controls whether interpreter output causes window to scroll."
      :type '(choice (const :tag "Don't scroll" nil)
                     (const :tag "Scroll selected window only" this)
                     (const :tag "Scroll unselected windows" others)
                     (other :tag "Scroll all windows" t))
      :group 'term)
    (define-custom *term-scroll-snap-to-bottom* #t
      "Control whether to keep the prompt at the bottom of the window."
      :version "28.1"
      :type 'boolean)
    (define-custom *term-scroll-show-maximum-output* #f
      "Controls how interpreter output causes window to scroll."
      :type 'boolean
      :group 'term)
    (define-custom *term-suppress-hard-newline* #f
      "Non-nil means interpreter should not break long lines with newlines."
      :version "24.4"
      :type 'boolean
      :group 'term)
    (define-custom *term-clear-full-screen-programs* #t
      "Whether to clear contents of full-screen terminal programs after exit."
      :version "29.1"
      :type 'boolean
      :group 'term)
    (define-custom *term-eol-on-send* #t
      "Non-nil means go to the end of the line before sending input."
      :type 'boolean
      :group 'term)
    (define-custom term-mode-hook '()
      "Called upon entry into term mode."
      :type 'hook
      :group 'term)
    (define-custom term-exec-hook '()
      "Called each time a process is exec'd by `term-exec'."
      :type 'hook
      :group 'term)
    (define-custom *term-buffer-maximum-size* 8192
      "The maximum size in lines for term buffers."
      :group 'term
      :type 'natnum
      :version "27.1")
    (define-custom *term-bind-function-keys* #f
      "If nil, don't alter <f1>, <f2> and so on."
      :type 'boolean
      :version "29.1")
    (define-custom *term-input-chunk-size* 512
      "Long inputs send to term processes are broken up into chunks of this size."
      :group 'term
      :type 'natnum)
    (define-custom *term-completion-autolist* #f
      "If non-nil, automatically list possibilities on partial completion."
      :group 'term
      :type 'boolean)
    (define-custom *term-completion-addsuffix* #t
      "If non-nil, add a `/' to completed directories, ` ' to file names."
      :group 'term
      :type '(choice (const :tag "No suffix" nil)
                     (cons (string :tag "dirsuffix") (string :tag "filesuffix"))
                     (other :tag "Suffix" t)))
    (define-custom *term-completion-recexact* #f
      "If non-nil, use shortest completion if characters cannot be added."
      :group 'term
      :type 'boolean)
    (define-custom *term-completion-fignore* '()
      "List of suffixes to be disregarded during file completion."
      :group 'term
      :type '(choice (const nil)
                     (repeat :tag "List of suffixes" string)))
    (define-custom term-load-hook '()
      "This hook is run when term is loaded in."
      :type 'hook)

    (%defaccessor term-input-autoexpand)
    (%defaccessor term-input-ignoredups)
    (%defaccessor term-input-ring-file-name)
    (%defaccessor term-char-mode-buffer-read-only)
    (%defaccessor term-set-terminal-size)
    (%defaccessor term-char-mode-point-at-process-mark)
    (%defaccessor term-scroll-to-bottom-on-output)
    (%defaccessor term-scroll-snap-to-bottom)
    (%defaccessor term-scroll-show-maximum-output)
    (%defaccessor term-suppress-hard-newline)
    (%defaccessor term-clear-full-screen-programs)
    (%defaccessor term-eol-on-send)
    (%defaccessor term-buffer-maximum-size)
    (%defaccessor term-bind-function-keys)
    (%defaccessor term-input-chunk-size)
    (%defaccessor term-completion-autolist)
    (%defaccessor term-completion-addsuffix)
    (%defaccessor term-completion-recexact)
    (%defaccessor term-completion-fignore)

    (make-obsolete-variable 'term-suppress-hard-newline #f "27.1")
    (make-obsolete-variable 'term-ansi-face-already-done
                            "it doesn't have any effect." "29.1")

    (define *term-pager-filter* (make-parameter #t))

    ;; Faces.
    (define ansi-term-color-vector
      (vector 'term
              'term-color-black 'term-color-red 'term-color-green
              'term-color-yellow 'term-color-blue 'term-color-magenta
              'term-color-cyan 'term-color-white
              'term-color-bright-black 'term-color-bright-red
              'term-color-bright-green 'term-color-bright-yellow
              'term-color-bright-blue 'term-color-bright-magenta
              'term-color-bright-cyan 'term-color-bright-white))

    (defface 'term '((#t :inherit default))
      "Default face to use in Term mode." ':group 'term)
    (defface 'term-bold '((#t :inherit ansi-color-bold))
      "Default face to use for bold text." ':group 'term ':version "28.1")
    (defface 'term-faint '((#t :inherit ansi-color-faint))
      "Default face to use for faint text." ':group 'term ':version "29.1")
    (defface 'term-italic '((#t :inherit ansi-color-italic))
      "Default face to use for italic text." ':group 'term ':version "29.1")
    (defface 'term-underline '((#t :inherit ansi-color-underline))
      "Default face to use for underlined text." ':group 'term ':version "28.1")
    (defface 'term-slow-blink '((#t :inherit ansi-color-slow-blink))
      "Default face to use for slowly blinking text." ':group 'term ':version "29.1")
    (defface 'term-fast-blink '((#t :inherit ansi-color-fast-blink))
      "Default face to use for rapidly blinking text." ':group 'term ':version "29.1")
    (defface 'term-color-black '((#t :inherit ansi-color-black)) "Black." ':group 'term ':version "28.1")
    (defface 'term-color-red '((#t :inherit ansi-color-red)) "Red." ':group 'term ':version "28.1")
    (defface 'term-color-green '((#t :inherit ansi-color-green)) "Green." ':group 'term ':version "28.1")
    (defface 'term-color-yellow '((#t :inherit ansi-color-yellow)) "Yellow." ':group 'term ':version "28.1")
    (defface 'term-color-blue '((#t :inherit ansi-color-blue)) "Blue." ':group 'term ':version "28.1")
    (defface 'term-color-magenta '((#t :inherit ansi-color-magenta)) "Magenta." ':group 'term ':version "28.1")
    (defface 'term-color-cyan '((#t :inherit ansi-color-cyan)) "Cyan." ':group 'term ':version "28.1")
    (defface 'term-color-white '((#t :inherit ansi-color-white)) "White." ':group 'term ':version "28.1")
    (defface 'term-color-bright-black '((#t :inherit ansi-color-bright-black)) "Bright black." ':group 'term ':version "28.1")
    (defface 'term-color-bright-red '((#t :inherit ansi-color-bright-red)) "Bright red." ':group 'term ':version "28.1")
    (defface 'term-color-bright-green '((#t :inherit ansi-color-bright-green)) "Bright green." ':group 'term ':version "28.1")
    (defface 'term-color-bright-yellow '((#t :inherit ansi-color-bright-yellow)) "Bright yellow." ':group 'term ':version "28.1")
    (defface 'term-color-bright-blue '((#t :inherit ansi-color-bright-blue)) "Bright blue." ':group 'term ':version "28.1")
    (defface 'term-color-bright-magenta '((#t :inherit ansi-color-bright-magenta)) "Bright magenta." ':group 'term ':version "28.1")
    (defface 'term-color-bright-cyan '((#t :inherit ansi-color-bright-cyan)) "Bright cyan." ':group 'term ':version "28.1")
    (defface 'term-color-bright-white '((#t :inherit ansi-color-bright-white)) "Bright white." ':group 'term ':version "28.1")

    ;; Keymaps.
    (define term-mode-map (make-sparse-keymap))
    (define-key term-mode-map (kbd "M-p") 'term-previous-input)
    (define-key term-mode-map (kbd "M-n") 'term-next-input)
    (define-key term-mode-map (kbd "M-r") 'term-previous-matching-input)
    (define-key term-mode-map (kbd "M-s") 'term-next-matching-input)
    (define-key term-mode-map (kbd "C-M-r") 'term-previous-matching-input-from-input)
    (define-key term-mode-map (kbd "C-M-s") 'term-next-matching-input-from-input)
    (define-key term-mode-map (kbd "C-M-l") 'term-show-output)
    (define-key term-mode-map (kbd "C-m") 'term-send-input)
    (define-key term-mode-map (kbd "C-d") 'term-delchar-or-maybe-eof)
    (define-key term-mode-map (kbd "C-c C-a") 'term-bol)
    (define-key term-mode-map (kbd "C-c C-u") 'term-kill-input)
    (define-key term-mode-map (kbd "C-c C-w") 'backward-kill-word)
    (define-key term-mode-map (kbd "C-c C-c") 'term-interrupt-subjob)
    (define-key term-mode-map (kbd "C-c C-z") 'term-stop-subjob)
    (define-key term-mode-map (kbd "C-c C-\\") 'term-quit-subjob)
    (define-key term-mode-map (kbd "C-c C-m") 'term-copy-old-input)
    (define-key term-mode-map (kbd "C-c C-o") 'term-kill-output)
    (define-key term-mode-map (kbd "C-c C-r") 'term-show-output)
    (define-key term-mode-map (kbd "C-c C-e") 'term-show-maximum-output)
    (define-key term-mode-map (kbd "C-c C-l") 'term-dynamic-list-input-ring)
    (define-key term-mode-map (kbd "C-c C-n") 'term-next-prompt)
    (define-key term-mode-map (kbd "C-c C-p") 'term-previous-prompt)
    (define-key term-mode-map (kbd "C-c C-d") 'term-send-eof)
    (define-key term-mode-map (kbd "C-c C-k") 'term-char-mode)
    (define-key term-mode-map (kbd "C-c C-j") 'term-line-mode)
    (define-key term-mode-map (kbd "C-c C-q") 'term-pager-toggle)

    (easy-menu-define term-complete-menu term-mode-map
      "Complete menu for Term mode."
      '("Complete"
        #("Complete Before Point" term-dynamic-complete t)
        #("Complete File Name" term-dynamic-complete-filename t)
        #("File Completion Listing" term-dynamic-list-filename-completions t)
        #("Expand File Name" term-replace-by-expanded-filename t)))
    (easy-menu-define term-in-out-menu term-mode-map
      "In/Out menu for Term mode."
      '("In/Out"
        #("Expand History Before Point" term-replace-by-expanded-history
          :active term-input-autoexpand)
        #("List Input History" term-dynamic-list-input-ring t)
        #("Previous Input" term-previous-input t)
        #("Next Input" term-next-input t)
        #("Previous Matching Current Input" term-previous-matching-input-from-input t)
        #("Next Matching Current Input" term-next-matching-input-from-input t)
        #("Previous Matching Input..." term-previous-matching-input t)
        #("Next Matching Input..." term-next-matching-input t)
        #("Backward Matching Input..." term-backward-matching-input t)
        #("Forward Matching Input..." term-forward-matching-input t)
        #("Copy Old Input" term-copy-old-input t)
        #("Kill Current Input" term-kill-input t)
        #("Show Current Output Group" term-show-output t)
        #("Show Maximum Output" term-show-maximum-output t)
        #("Backward Output Group" term-previous-prompt t)
        #("Forward Output Group" term-next-prompt t)
        #("Kill Current Output Group" term-kill-output t)))

    (define term-pager-break-map (make-keymap))
    (define-key term-pager-break-map (vector 27) (lookup-key (current-global-map) (vector 27)))
    (define-key term-pager-break-map (kbd "C-x") (lookup-key (current-global-map) (kbd "C-x")))
    (define-key term-pager-break-map (kbd "C-u") (lookup-key (current-global-map) (kbd "C-u")))
    (define-key term-pager-break-map (kbd "SPC") 'term-pager-page)
    (define-key term-pager-break-map (kbd "C-m") 'term-pager-line)
    (define-key term-pager-break-map (kbd "?") 'term-pager-help)
    (define-key term-pager-break-map (kbd "h") 'term-pager-help)
    (define-key term-pager-break-map (kbd "b") 'term-pager-back-page)
    (define-key term-pager-break-map (kbd "DEL") 'term-pager-back-line)
    (define-key term-pager-break-map (kbd "q") 'term-pager-discard)
    (define-key term-pager-break-map (kbd "D") 'term-pager-disable)
    (define-key term-pager-break-map (kbd "<") 'term-pager-bob)
    (define-key term-pager-break-map (kbd ">") 'term-pager-eob)

    (define term-raw-map (make-keymap))
    (let ((esc-map (make-keymap)) (i 0))
      (while (< i 128)
        (define-key term-raw-map (vector i) 'term-send-raw)
        (unless (or (= i 79) (= i 91))
          (define-key esc-map (vector i) 'term-send-raw-meta))
        (set! i (+ i 1)))
      (define-key term-raw-map (vector 'remap 'self-insert-command) 'term-send-raw)
      (define-key term-raw-map (vector 27) esc-map))
    (define-key term-raw-map (kbd "<mouse-2>") 'term-mouse-paste)
    (define-key term-raw-map (kbd "<up>") 'term-send-up)
    (define-key term-raw-map (kbd "<down>") 'term-send-down)
    (define-key term-raw-map (kbd "<right>") 'term-send-right)
    (define-key term-raw-map (kbd "<left>") 'term-send-left)
    (define-key term-raw-map (kbd "C-<up>") 'term-send-ctrl-up)
    (define-key term-raw-map (kbd "C-<down>") 'term-send-ctrl-down)
    (define-key term-raw-map (kbd "C-<right>") 'term-send-ctrl-right)
    (define-key term-raw-map (kbd "C-<left>") 'term-send-ctrl-left)
    (define-key term-raw-map (kbd "<delete>") 'term-send-del)
    (define-key term-raw-map (kbd "<deletechar>") 'term-send-del)
    (define-key term-raw-map (kbd "<backspace>") 'term-send-backspace)
    (define-key term-raw-map (kbd "<home>") 'term-send-home)
    (define-key term-raw-map (kbd "<end>") 'term-send-end)
    (define-key term-raw-map (kbd "<insert>") 'term-send-insert)
    (define-key term-raw-map (kbd "S-<prior>") 'scroll-down)
    (define-key term-raw-map (kbd "S-<next>") 'scroll-up)
    (define-key term-raw-map (kbd "S-<insert>") 'term-paste)
    (define-key term-raw-map (kbd "<prior>") 'term-send-prior)
    (define-key term-raw-map (kbd "<next>") 'term-send-next)
    (define-key term-raw-map (kbd "<xterm-paste>") 'term--xterm-paste)
    (define-key term-raw-map (kbd "C-/") 'term-send-C-_)
    (define-key term-raw-map (kbd "C-@") 'term-send-C-@)
    (define-key term-raw-map (kbd "C-M-/") 'term-send-C-M-_)
    (define-key term-raw-map (kbd "C-M-@") 'term-send-C-M-@)
    (when (term-bind-function-keys)
      (let loop ((key 0))
        (when (< key 21)
          (keymap-set term-raw-map (format "<f~a>" key) 'term-send-function-key)
          (loop (+ key 1)))))

    (easy-menu-define term-terminal-menu
      (list term-mode-map term-raw-map term-pager-break-map)
      "Terminal menu for Term mode."
      '("Terminal"
        #("Line mode" term-line-mode :active (term-in-char-mode)
          :help "Switch to line (cooked) sub-mode of term mode")
        #("Character mode" term-char-mode :active (term-in-line-mode)
          :help "Switch to char (raw) sub-mode of term mode")
        #("Paging" term-pager-toggle :style toggle :selected term-pager-count
          :help "Toggle paging feature")))

    (easy-menu-define term-signals-menu
      (list term-mode-map term-raw-map term-pager-break-map)
      "Signals menu for Term mode."
      '("Signals"
        #("BREAK" term-interrupt-subjob :active t :help "Interrupt the current subjob")
        #("STOP" term-stop-subjob :active t :help "Stop the current subjob")
        #("CONT" term-continue-subjob :active t
          :help "Send CONT signal to process buffer's process group")
        #("QUIT" term-quit-subjob :active t :help "Send quit signal to the current subjob")
        #("KILL" term-kill-subjob :active t :help "Send kill signal to the current subjob")
        #("EOF" term-send-eof :active t
          :help "Send an EOF to the current buffer's process")))

    (easy-menu-define term-pager-menu term-pager-break-map
      "Menu for Term pager mode."
      '("More pages?"
        #("1 page forwards" term-pager-page t)
        #("1 page backwards" term-pager-back-page t)
        #("1 line backwards" term-pager-back-line t)
        #("1 line forwards" term-pager-line t)
        #("Goto to beginning" term-pager-bob t)
        #("Goto to end" term-pager-eob t)
        #("Discard remaining output" term-pager-discard t)
        #("Disable paging" term-pager-toggle t)
        #("Help" term-pager-help t)))

    (define term-raw-escape-map (make-sparse-keymap))
    (set-keymap-parent term-raw-escape-map (lookup-key (current-global-map) (kbd "C-x")))
    (define-key term-raw-escape-map (kbd "C-v") (lookup-key (current-global-map) (kbd "C-v")))
    (define-key term-raw-escape-map (kbd "C-u") (lookup-key (current-global-map) (kbd "C-u")))
    (define-key term-raw-escape-map (kbd "C-q") 'term-pager-toggle)
    (define-key term-raw-escape-map (kbd "C-k") 'term-char-mode)
    (define-key term-raw-escape-map (kbd "C-j") 'term-line-mode)
    (define-key term-raw-escape-map (kbd "M-x") 'execute-extended-command)

    (define (term-set-escape-char key)
      "Change `term-escape-char' and keymaps that depend on it."
      (when (term-escape-char)
        (define-key term-raw-map (term-escape-char) 'term-send-raw)
        (keymap-unset term-raw-escape-map (term-escape-char) #t))
      (set!term-escape-char (if (vector? key) key (vector key)))
      (define-key term-raw-map (term-escape-char) term-raw-escape-map)
      (define-key term-raw-escape-map (term-escape-char) 'term-send-raw))

    (term-set-escape-char (or #f (integer->char 3)))

    (put 'term-mode 'mode-class 'special)

    (define (term-ansi-reset)
      (set!term-current-face 'term)
      (set!term-ansi-current-bold #f)
      (set!term-ansi-current-faint #f)
      (set!term-ansi-current-italic #f)
      (set!term-ansi-current-underline #f)
      (set!term-ansi-current-slow-blink #f)
      (set!term-ansi-current-fast-blink #f)
      (set!term-ansi-current-reverse #f)
      (set!term-ansi-current-color #f)
      (set!term-ansi-current-invisible #f)
      (set!term-ansi-current-bg-color #f))

    (define (term--reset-scroll-region)
      "Set the scroll region to the full height of the terminal."
      (term-set-scroll-region 0 (term--last-line)))

    (define (term--last-line) (- (term-height) 1))

    (define (term-set-scroll-region top bottom)
      "Set scrolling region."
      (set!term-scroll-start
       (if (or (< top 0) (>= top (term-height))) 0 top))
      (set!term-scroll-end
       (if (or (<= bottom (term-scroll-start))
               (> bottom (term--last-line)))
           (term--last-line)
           bottom))
      (set!term-scroll-with-delete
       (or (term-using-alternate-sub-buffer)
           (not (and (= (term-scroll-start) 0)
                     (= (term-scroll-end) (term--last-line))))))
      (term-move-columns (- (term-current-column)))
      (term-goto 0 0))


    (define (term--update-term-menu . args)
      (let ((force (and (pair? args) (car args))))
        (when (and (lookup-key term-mode-map (kbd "<menu-bar> <terminal>"))
                   (or force (frame-or-buffer-changed-p)))
          (let ((buffer-list (match-buffers '(derived-mode . term-mode))))
            (easy-menu-change
             #f
             "Terminal Buffers"
             (mapcar
              (lambda (buffer)
                (vector (format "%s (%s)" (buffer-name buffer)
                                (abbreviate-file-name
                                 (buffer-local-value buffer 'default-directory #f)))
                        (lambda ()
                          (switch-to-buffer buffer))))
              buffer-list)
             #f
             term-terminal-menu)))))

    (define-syntax term-vertical-motion
      (syntax-rules ()
        ((_ count) (funcall (term-vertical-motion-function) count))))

    (define-derived-mode (term-mode fundamental-mode "Term" term-mode-map
                                      term-mode-hook)
      "Major mode for interacting with an inferior interpreter.
The interpreter name is same as buffer name, sans the asterisks.

There are two submodes: line mode and char mode.  By default, you are
in char mode.  In char sub-mode, each character (except
`term-escape-char') is sent immediately to the subprocess.
The escape character is equivalent to the usual meaning of \\`C-x'.

In line mode, you send a line of input at a time; use
\\[term-send-input] to send.

In line mode, this maintains an input history of size
`term-input-ring-size', and you can access it with the commands
\\[term-next-input], \\[term-previous-input], and
\\[term-dynamic-list-input-ring].  Input ring history expansion can be
achieved with the commands \\[term-replace-by-expanded-history] or
\\[term-magic-space].  Input ring expansion is controlled by the
variable `term-input-autoexpand', and addition is controlled by the
variable `term-input-ignoredups'.

Input to, and output from, the subprocess can cause the window to scroll to
the end of the buffer.  See variables `term-scroll-snap-to-bottom',
and `term-scroll-to-bottom-on-output'.

If you accidentally suspend your process, use \\[term-continue-subjob]
to continue it.

Entry to this mode runs the hooks on `term-mode-hook'."
      :interactive #f
      (set-buffer-local-value! (current-buffer) 'indent-tabs-mode #f)
      (set!term-home-marker (copy-marker 0))
      (set!term-height (inexact->exact (floor (window-screen-lines))))
      (set!term-width (window-max-chars-per-line))
      (set!term-last-input-start (make-marker))
      (set!term-last-input-end (make-marker))
      (set!term-last-input-match "")
      (set!term-auto-margins #t)
      ;; These local variables are set to their local values:
      (set!term-saved-home-marker #f)
      (set!term-saved-cursor #f)
      (set!term-prompt-regexp "^")
      (set!term-input-ring-size 32)
      (set!term-input-ring #f)
      (set!term-input-ring-file-name #f)
      (set!term-input-ring-index #f)
      (unless (term-input-ring)
        (set!term-input-ring (make-ring (term-input-ring-size))))
      (set!term-ansi-at-host (system-name))
      (set!term-ansi-at-dir (default-directory))
      (set!term-ansi-at-message #f)
      (set!term-buffer-maximum-size (*term-buffer-maximum-size*))
      (set!term-ansi-current-bold #f)
      (set!term-ansi-current-color #f)
      (set!term-ansi-face-already-done #f)
      (set!term-ansi-current-bg-color #f)
      (set!term-ansi-current-underline #f)
      (set!term-ansi-current-reverse #f)
      (set!term-ansi-current-invisible #f)
      (set!term-terminal-undecoded-bytes #f)
      (set!term-do-line-wrapping #f)
      (set!term-kill-echo-list #f)
      (set!term-start-line-column-value 0)
      (set!term-current-column-value 0)
      (set!term-current-row-value 0)
      (set!term-log-buffer #f)
      (set!term-pager-count #f)
      (set!term-pager-old-local-map #f)
      (set!term-old-mode-map #f)
      (set!term-insert-mode #f)
      (set!term-completion-fignore (*term-completion-fignore*))
      (set!term-get-old-input term-get-old-input-default)
      (set!term-matching-input-from-input-string "")
      (set!term-input-autoexpand (*term-input-autoexpand*))
      (set!term-input-ignoredups (*term-input-ignoredups*))
      (set!term-delimiter-argument-list '())
      (set!term-input-filter (lambda (str) (not (string-match "\\`\\s *\\'" str))))
      (set!term-input-sender term-simple-send)
      (set!term-eol-on-send (*term-eol-on-send*))
      (set!term-scroll-to-bottom-on-output *term-scroll-to-bottom-on-output*)
      (set!term-scroll-show-maximum-output *term-scroll-show-maximum-output*)
      (set!term-ptyp (*process-connection-type*))
      (set!term-vertical-motion-function vertical-motion)
      (set!term-pending-delete-marker (make-marker))
      (set!term-current-face 'term)
      (term-ansi-reset)
      (add-hook *menu-bar-update-hook* term--update-term-menu)
      (set!term-pending-frame #f)
      (set-buffer-local-value! (current-buffer) 'font-lock-defaults (list #f #t))
      (add-hook read-only-mode-hook term-line-mode-buffer-read-only-update #f #t)
      (term--reset-scroll-region)
      (or (term-input-ring)
          (set!term-input-ring (make-ring (term-input-ring-size))))
      (term-update-mode-line))

    (define (term--remove-fake-newlines)
      (goto-char (point-min))
      (let loop ((fake-newline #f))
        (set! fake-newline (next-single-property-change (point) 'term-line-wrap))
        (when fake-newline
          (goto-char fake-newline)
          (parameterize ((*inhibit-read-only* #t))
            (delete-char 1))
          (loop #f))))

    (define (term--filter-buffer-substring content)
      (with-temp-buffer
        (insert content)
        (term--remove-fake-newlines)
        (buffer-string)))

    (define (term--unwrap-visible-long-lines width)
      (save-excursion
        (goto-char (term-home-marker))
        (move-to-column width)
        (while (not (eobp))
          (if (eolp)
              (forward-char)
              (parameterize ((*inhibit-read-only* #t))
                (term-unwrap-line)))
          (move-to-column width))))

    (define (term-reset-size height width)
      (when (or (not (= height (term-height)))
                (not (= width (term-width))))
        (when (not (= width (term-width)))
          (save-excursion
            (term--remove-fake-newlines)))
        (let ((point (point))
              (home-marker (marker-position (term-home-marker))))
          (set!term-height height)
          (set!term-width width)
          (set!term-start-line-column-value #f)
          (set!term-current-row-value #f)
          (set!term-current-column-value #f)
          (term--reset-scroll-region)
          (term--unwrap-visible-long-lines width)
          (set!term-start-line-column-value #f)
          (set!term-current-row-value #f)
          (set!term-current-column-value #f)
          (goto-char point)
          (when (term-using-alternate-sub-buffer)
            (term-handle-deferred-scroll)
            (when (> (%term-pos (term-home-marker)) home-marker)
              (parameterize ((*inhibit-read-only* #t))
                (delete-region home-marker (term-home-marker))))))))

    (define (term-check-kill-echo-list)
      (let ((cur (term-kill-echo-list)) (found #f) (save-point (point)))
        (dynamic-wind
         (lambda () #f)
         (lambda ()
           (end-of-line)
           (let loop ()
             (when cur
               (let* ((str (car cur)) (len (%length str))
                      (start (- (point) len)))
                 (if (and (>= start (point-min))
                          (string=? str (buffer-substring start (point))))
                     (begin
                       (delete-char (- len))
                       (set!term-kill-echo-list (cdr cur))
                       (set!term-current-column-value #f)
                       (set!term-current-row-value #f)
                       (set!term-start-line-column-value #f)
                       (set! cur #f) (set! found #t))
                     (set! cur (cdr cur))))
               (unless found (loop)))))
         (lambda ()
           (unless found (goto-char save-point))))
        found))

    (define (term-send-raw-string chars)
      (deactivate-mark)
      (let ((proc (get-buffer-process (current-buffer))))
        (if (not proc)
            (error "Current buffer has no process")
            (begin
              (goto-char (process-mark proc))
              (when (term-pager-enabled)
                (set!term-pager-count (term-current-row)))
              (process-send-string proc chars)))))

    (define-command (term-send-raw)
      "Send last typed character to the terminal-emulator without any interpretation."
      (interactive)
      (let ((keys (this-command-keys)))
        (term-send-raw-string (string (aref keys (- (%length keys) 1))))))

    (define-command (term-send-raw-meta)
      (interactive)
      (let ((char (*last-read-event*)))
        (when (symbol? char)
          (let ((tmp (get char 'event-symbol-elements)))
            (if tmp (set! char (car tmp)))
            (and (symbol? char)
                 (set! tmp (get char 'ascii-character))
                 (set! char tmp))))
        (when (number? char)
          (let ((base (event-basic-type char))
                (mods (delq 'meta (event-modifiers char))))
            (if (memq 'control mods)
                (set! mods (delq 'shift mods)))
            (term-send-raw-string
             (format "\x1b%c"
                     (event-convert-list (append mods (list base)))))))))

    (define-command (term-mouse-paste click)
      "Insert the primary selection at the position clicked on."
      (interactive "e")
      (run-hooks (*mouse-leave-buffer-hook*))
      (mouse-set-point click)
      (let ((select-active-regions #f))
        (term-send-raw-string (gui-get-primary-selection))))

    (define-command (term-paste)
      "Insert the last stretch of killed text at point."
      (interactive)
      (term-send-raw-string (current-kill 0)))

    (define-command (term--xterm-paste event)
      "Insert the text pasted in an XTerm bracketed paste operation."
      (interactive "e")
      (unless (eq? (car-safe event) 'xterm-paste)
        (error "term--xterm-paste must be found to xterm-paste event"))
      (let ((str (nth 1 event)))
        (unless (string? str)
          (error "term--xterm-paste provided event does not contain paste text"))
        (term-send-raw-string str)))

    (define (term--send-seq s) (term-send-raw-string s))
    (define-command (term-send-up) (interactive) (term-send-raw-string "\x1bOA"))
    (define-command (term-send-down) (interactive) (term-send-raw-string "\x1bOB"))
    (define-command (term-send-right) (interactive) (term-send-raw-string "\x1bOC"))
    (define-command (term-send-left) (interactive) (term-send-raw-string "\x1bOD"))
    (define-command (term-send-ctrl-up) (interactive) (term-send-raw-string "\x1b[1;5A"))
    (define-command (term-send-ctrl-down) (interactive) (term-send-raw-string "\x1b[1;5B"))
    (define-command (term-send-ctrl-right) (interactive) (term-send-raw-string "\x1b[1;5C"))
    (define-command (term-send-ctrl-left) (interactive) (term-send-raw-string "\x1b[1;5D"))
    (define-command (term-send-home) (interactive) (term-send-raw-string "\x1b[1~"))
    (define-command (term-send-insert) (interactive) (term-send-raw-string "\x1b[2~"))
    (define-command (term-send-end) (interactive) (term-send-raw-string "\x1b[4~"))
    (define-command (term-send-prior) (interactive) (term-send-raw-string "\x1b[5~"))
    (define-command (term-send-next) (interactive) (term-send-raw-string "\x1b[6~"))
    (define-command (term-send-del) (interactive) (term-send-raw-string "\x1b[3~"))
    (define-command (term-send-backspace) (interactive) (term-send-raw-string "\x7f"))
    (define-command (term-send-C-_) (interactive) (term-send-raw-string "\x1f"))
    (define-command (term-send-C-@) (interactive) (term-send-raw-string "\x00"))
    (define-command (term-send-C-M-_) (interactive) (term-send-raw-string "\x1b\x1f"))
    (define-command (term-send-C-M-@) (interactive) (term-send-raw-string "\x1b\x00"))

    (define-command (term-send-function-key)
      "If bound to a function key, this will send that key to the underlying shell."
      (interactive)
      (let ((key (this-command-keys-vector)))
        (when (and (= (%length key) 1)
                   (symbol? (elt key 0)))
          (let ((name (symbol->string (elt key 0))))
            (when (string-match "\\`f\\([0-9]+\\)\\'" name)
              (let* ((num (string-to-number (match-string 1 name)))
                     (ansi (cond ((<= num 5) (+ num 10))
                                 ((<= num 10) (+ num 11))
                                 ((<= num 14) (+ num 12))
                                 ((<= num 16) (+ num 13))
                                 ((<= num 20) (+ num 14)))))
                (when ansi
                  (term-send-raw-string (format "\x1b[%d~" ansi)))))))))

    (define-command (term-char-mode)
      "Switch to char (\"raw\") sub-mode of term mode."
      (interactive)
      (when (term-in-line-mode)
        (set!term-old-mode-map (current-local-map))
        (use-local-map term-raw-map)
        (when (term-char-mode-buffer-read-only)
          (set!buffer-read-only (current-buffer) #t))
        (add-hook *pre-command-hook* term-set-goto-process-mark #f #t)
        (add-hook *post-command-hook* term-goto-process-mark-maybe #f #t)
        (let ((pmark (process-mark (get-buffer-process (current-buffer)))))
          (when (> (point) (%term-pos pmark))
            (dynamic-wind
             (lambda () #f)
             (lambda ()
               (set!term-input-sender term-send-string)
               (end-of-line)
               (term-send-input))
             (lambda ()
               (set!term-input-sender term-simple-send)))))
        (term-update-mode-line)))

    (define-command (term-line-mode)
      "Switch to line (\"cooked\") sub-mode of term mode."
      (interactive)
      (when (term-in-char-mode)
        (when (term-char-mode-buffer-read-only)
          (set!buffer-read-only (current-buffer) (term-line-mode-buffer-read-only)))
        (remove-hook *pre-command-hook* term-set-goto-process-mark #t)
        (remove-hook *post-command-hook* term-goto-process-mark-maybe #t)
        (use-local-map (term-old-mode-map))
        (term-update-mode-line)))

    (define (term-line-mode-buffer-read-only-update)
      "Update the user-set state of `buffer-read-only' in `term-line-mode'."
      (when (term-in-line-mode)
        (set!term-line-mode-buffer-read-only (buffer-read-only? (current-buffer)))))

    (define (term-update-mode-line)
      (let ((term-mode-str
             (if (term-in-char-mode)
                 (propertize "char"
                             'help-echo "mouse-1: Switch to line mode"
                             'mouse-face 'mode-line-highlight
                             'local-map
                             '(keymap
                               (mode-line keymap (down-mouse-1 . term-line-mode))))
                 (propertize "line"
                             'help-echo "mouse-1: Switch to char mode"
                             'mouse-face 'mode-line-highlight
                             'local-map
                             '(keymap
                               (mode-line keymap (down-mouse-1 . term-char-mode))))))
            (term-page
             (when (term-pager-enabled)
               (concat " "
                       (propertize
                        "page"
                        'help-echo "mouse-1: Disable paging"
                        'mouse-face 'mode-line-highlight
                        'local-map
                        '(keymap
                          (mode-line keymap (down-mouse-1 . term-pager-toggle)))))))
            (serial-item-speed #f)
            (serial-item-config #f)
            (proc (get-buffer-process (current-buffer))))
        (when (and (term-check-proc (current-buffer))
                   (equal? (process-type proc) 'serial))
          (let ((temp (serial-speed)))
            (set! serial-item-speed
                  (list ':propertize
                        (or (and temp (format " %d" temp)) "")
                        'help-echo "mouse-1: Change the speed of the serial port"
                        'mouse-face 'mode-line-highlight
                        'local-map '(keymap (mode-line keymap
                                            (down-mouse-1 . serial-mode-line-speed-menu-1))))))
          (let ((temp (process-contact proc ':summary)))
            (set! serial-item-config
                  (list ':propertize
                        (or (and temp (format " %s" temp)) "")
                        'help-echo "mouse-1: Change the configuration of the serial port"
                        'mouse-face 'mode-line-highlight
                        'local-map '(keymap (mode-line keymap
                                             (down-mouse-1 . serial-mode-line-config-menu-1)))))))
        (set-buffer-local-value!
         (current-buffer) 'mode-line-process
         (list ": " term-mode-str term-page
               serial-item-speed
               serial-item-config
               " %s")))
      (force-mode-line-update))

    (define (term-check-proc buffer)
      "Non-nil if there is a process associated w/buffer BUFFER, and it is alive."
      (let ((proc (get-buffer-process buffer)))
        (and proc (memq (process-status proc) '(run stop open listen connect)))))

    (define-command (make-term name program . rest)
      "Make a term process NAME in a buffer, running PROGRAM."
      (interactive)
      (let* ((startfile (and (pair? rest) (car rest)))
             (switches (if (pair? rest) (cdr rest) '()))
             (buffer (get-buffer-create (concat "*" name "*"))))
        (cond ((not (term-check-proc buffer))
               (with-current-buffer buffer (term-mode))
               (term-exec buffer name program startfile switches)))
        buffer))

    (define-command (term program)
      "Start a terminal-emulator in a new buffer."
      (interactive (list (read-shell-command "Run program: "
                                             (or explicit-shell-file-name
                                                 (getenv "ESHELL")
                                                 shell-file-name))))
      (let ((prog (split-string-shell-command program)))
        (set-buffer (apply make-term "terminal" (car prog) #f (cdr prog))))
      (term-char-mode)
      (pop-to-buffer-same-window "*terminal*"))

    (define (term-exec buffer name command startfile switches)
      "Start up a process in buffer for term modes."
      (with-current-buffer buffer
        (let ((proc (get-buffer-process buffer)))
          (when proc (delete-process proc)))
        (let ((proc (term-exec-1 name buffer command switches)))
          (set!term-ptyp (*process-connection-type*))
          (goto-char (point-max))
          (set-marker (process-mark proc) (point))
          (set-process-filter proc term-emulate-terminal)
          (set-process-sentinel proc term-sentinel)
          (when startfile
            (sleep-for 1)
            (goto-char (point-max))
            (insert-file-contents startfile)
            (term-send-string
             proc (delete-and-extract-region (point) (point-max))))))
      (run-hooks term-exec-hook)
      buffer)

    (define (term-sentinel proc msg)
      "Sentinel for term buffers."
      (let ((buffer (process-buffer proc)))
        (when (memq (process-status proc) '(signal exit))
          (if (null? (buffer-name buffer))
              (set-process-buffer proc #f)
              (with-current-buffer buffer
                (use-local-map #f)
                (term-handle-exit (process-name proc) msg)
                (delete-process proc))))))

    (define (term-handle-exit process-name msg)
      "Write process exit (or other change) message MSG in the current buffer."
      (let ((buffer-read-only #f)
            (omax (point-max))
            (opoint (point)))
        (remove-hook *pre-command-hook* term-set-goto-process-mark #t)
        (remove-hook *post-command-hook* term-goto-process-mark-maybe #t)
        (goto-char omax)
        (insert "\nProcess " process-name " " msg)
        (force-mode-line-update)
        (when (and opoint (< opoint omax))
          (goto-char opoint))))

    (define (term--bash-needs-EMACSp)
      "Return t if Bash is old, nil if it is new or not in use."
      (eq? 43
           (let ((v (term--bash-needs-EMACS-status)))
             (or v
                 (let ((status
                        (let ((*process-environment*
                               (cons (string-append "BASH_ENV="
                                                    (or (getenv "BASH_ENV") ""))
                                     (*process-environment*))))
                          (catch 'err
                            (lambda ()
                              (guard (e (#t 0))
                                (call-process
                                 "bash" #f #f #f "-c"
                                 "case $BASH_VERSION in [0123].*|4.[0123].*) exit 43;; esac")))
                            (lambda (k . a) 0)))))
                   (set!term--bash-needs-EMACS-status status)
                   status)))))

    (define (term-generate-db-directory)
      "Return the name of a directory holding Emacs's terminfo files."
      ;; `data-directory` is absent from this tree; `featurep 'android` is
      ;; always false, so `data-directory` (the else branch) would be
      ;; returned.  We return the tree's data path.
      "/usr/share/emacs/etc")

    (define (term-exec-1 name buffer command switches)
      (let* ((stty-cmd
              (format "stty -nl echo rows %d columns %d sane 2>%s;if [ $1 = .. ]; then shift; fi; exec \"$@\""
                      (term-height) (term-width) null-device))
             (env
              (nconc
               (list
                (format "TERM=%s" (term-term-name))
                (format "TERMINFO=%s" (term-generate-db-directory))
                (format term-termcap-format "TERMCAP="
                        (term-term-name) (term-height) (term-width))
                (format "INSIDE_EMACS=%s,term:%s"
                        emacs-version term-protocol-version))
               (if (term-set-terminal-size)
                   (list (format "LINES=%d" (term-height))
                         (format "COLUMNS=%d" (term-width)))
                   '())
               (*process-environment*)))
             (*process-connection-type* #t))
        (when (term--bash-needs-EMACSp)
          (set! env (cons (format "EMACS=%s (term:%s)"
                                  emacs-version term-protocol-version)
                          env)))
        (apply start-process name buffer "/bin/sh" "-c" stty-cmd ".."
               command switches)))



    (define-command (term-read-input-ring . args)
      "Set the buffer's `term-input-ring' from a history file."
      (interactive)
      (let ((silent (and (pair? args) (car args))))
        (cond ((or (not (term-input-ring-file-name))
                   (equal? (term-input-ring-file-name) ""))
               #f)
              ((not (file-readable-p (term-input-ring-file-name)))
               (or silent
                   (message "Cannot read history file %s"
                            (term-input-ring-file-name))))
              (else
               (let ((file (term-input-ring-file-name))
                     (count 0)
                     (ring (make-ring (term-input-ring-size))))
                 (with-temp-buffer
                   (insert-file-contents file)
                   (goto-char (point-max))
                   (while (and (< count (term-input-ring-size))
                               (re-search-backward "^[ \t]*\\([^#\n].*\\)[ \t]*$"
                                                   #f #t))
                     (let ((history (buffer-substring (match-beginning 1)
                                                      (match-end 1))))
                       (when (or (not (term-input-ignoredups))
                                 (ring-empty-p ring)
                                 (not (string-equal (ring-ref ring 0) history)))
                         (ring-insert-at-beginning ring history)))
                     (set! count (+ count 1))))
                 (set!term-input-ring ring)
                 (set!term-input-ring-index #f))))))

    (define-command (term-write-input-ring)
      "Write the buffer's `term-input-ring' to a history file."
      (interactive)
      (cond ((or (not (term-input-ring-file-name))
                 (equal? (term-input-ring-file-name) "")
                 (not (term-input-ring))
                 (ring-empty-p (term-input-ring)))
             #f)
            ((not (file-writable-p (term-input-ring-file-name)))
             (message "Cannot write history file %s"
                      (term-input-ring-file-name)))
            (else
             (let* ((history-buf (get-buffer-create " *Temp Input History*"))
                    (ring (term-input-ring))
                    (file (term-input-ring-file-name))
                    (index (ring-length ring)))
               (with-current-buffer history-buf
                 (erase-buffer)
                 (while (> index 0)
                   (set! index (- index 1))
                   (insert (ring-ref ring index) "\n"))
                 (write-region (buffer-string) #f file #f 'no-message)
                 (kill-buffer #f))))))

    (define-command (term-dynamic-list-input-ring)
      "List in help buffer the buffer's input history."
      (interactive)
      (if (or (not (ring-p (term-input-ring)))
              (ring-empty-p (term-input-ring)))
          (message "No history")
          (let ((history '())
                (history-buffer " *Input History*")
                (index (- (ring-length (term-input-ring)) 1))
                (conf (current-window-configuration)))
            (while (>= index 0)
              (set! history (cons (ring-ref (term-input-ring) index) history))
              (set! index (- index 1)))
            (with-output-to-temp-buffer history-buffer
              (display-completion-list history #f)
              (set-buffer history-buffer)
              (forward-line 3)
              (while (search-backward "completion" #f 'move)
                (replace-match "history reference")))
            (sit-for 0)
            (message "Hit space to flush")
            (let ((ch (read-char-event)))
              (if (eq? ch #\space)
                  (set-window-configuration conf)
                  (*unread-command-events*
                   (cons ch (*unread-command-events*))))))))

    (define (term-regexp-arg prompt)
      "Return list of regexp and prefix arg using PROMPT."
      (let* ((regexp (read-from-minibuffer prompt #f #f #f
                                           minibuffer-history-search-history)))
        (list (if (string-equal regexp "")
                  #f
                  regexp)
              (prefix-numeric-value (current-prefix-arg)))))

    (define (term-search-arg arg)
      "First make sure there is a ring and that we are after the process mark."
      (cond ((not (term-after-pmark-p))
             (error "Not at command line"))
            ((or (not (term-input-ring))
                 (ring-empty-p (term-input-ring)))
             (error "Empty input ring"))
            ((= arg 0)
             (set!term-input-ring-index #f)
             1)
            (else arg)))

    (define (term-search-start arg)
      (if (term-input-ring-index)
          (mod (+ (term-input-ring-index) (if (> arg 0) 1 -1))
               (ring-length (term-input-ring)))
          (if (>= arg 0)
              0
              (- (ring-length (term-input-ring)) 1))))

    (define (term-previous-input-string arg)
      "Return the string ARG places along the input ring."
      (ring-ref (term-input-ring)
                (if (term-input-ring-index)
                    (mod (+ arg (term-input-ring-index))
                         (ring-length (term-input-ring)))
                    arg)))

    (define-command (term-previous-input arg)
      "Cycle backwards through input history."
      (interactive "*p")
      (term-previous-matching-input "." arg))

    (define-command (term-next-input arg)
      "Cycle forwards through input history."
      (interactive "*p")
      (term-previous-input (- arg)))

    (define (term-previous-matching-input-string regexp arg)
      "Return the string matching REGEXP ARG places along the input ring."
      (let* ((pos (term-previous-matching-input-string-position regexp arg)))
        (when pos (ring-ref (term-input-ring) pos))))

    (define (term-previous-matching-input-string-position
             regexp arg . args)
      "Return the index matching REGEXP ARG places along the input ring."
      (let ((start (and (pair? args) (car args))))
        (when (or (not (ring-p (term-input-ring)))
                  (ring-empty-p (term-input-ring)))
          (error "No history"))
        (let* ((len (ring-length (term-input-ring)))
               (motion (if (> arg 0) 1 -1))
               (n (mod (- (or start (term-search-start arg)) motion) len))
               (tried-each-ring-item #f)
               (prev #f))
          (while (and (not (= arg 0)) (not tried-each-ring-item))
            (set! prev n)
            (set! n (mod (+ n motion) len))
            (while (and (< n len) (not tried-each-ring-item)
                        (not (string-match regexp
                                           (ring-ref (term-input-ring) n))))
              (set! prev n)
              (set! n (mod (+ n motion) len))
              (set! tried-each-ring-item (= n prev)))
            (set! arg (if (> arg 0) (- arg 1) (+ arg 1))))
          (when (string-match regexp (ring-ref (term-input-ring) n))
            n))))

    (define-command (term-previous-matching-input regexp n)
      "Search backwards through input history for match for REGEXP."
      (interactive (term-regexp-arg "Previous input matching (regexp): "))
      (set! n (term-search-arg n))
      (let ((pos (term-previous-matching-input-string-position regexp n)))
        (if (not pos)
            (error "Not found")
            (begin
              (set!term-input-ring-index pos)
              (message "History item: %d" (+ pos 1))
              (delete-region
               (process-mark (get-buffer-process (current-buffer)))
               (point))
              (insert (ring-ref (term-input-ring) pos))))))

    (define-command (term-next-matching-input regexp n)
      "Search forwards through input history for match for REGEXP."
      (interactive (term-regexp-arg "Next input matching (regexp): "))
      (term-previous-matching-input regexp (- n)))

    (define-command (term-previous-matching-input-from-input n)
      "Search backwards through input history for match for current input."
      (interactive "p")
      (when (not (memq (*last-command*)
                       '(term-previous-matching-input-from-input
                         term-next-matching-input-from-input)))
        (set!term-matching-input-from-input-string
         (buffer-substring
          (process-mark (get-buffer-process (current-buffer)))
          (point)))
        (set!term-input-ring-index #f))
      (term-previous-matching-input
       (concat "^" (regexp-quote (term-matching-input-from-input-string)))
       n))

    (define-command (term-next-matching-input-from-input n)
      "Search forwards through input history for match for current input."
      (interactive "p")
      (term-previous-matching-input-from-input (- n)))

    (define-command (term-replace-by-expanded-history . args)
      "Expand input command history references before point."
      (interactive)
      (let ((silent (and (pair? args) (car args))))
        (when (and (term-input-autoexpand)
                   (string-match "[!^]" ((term-get-old-input)))
                   (save-excursion (beginning-of-line)
                                   (looking-at (term-prompt-regexp))))
          (let ((previous-modified-tick (buffer-modified-tick)))
            (message "Expanding history references...")
            (term-replace-by-expanded-history-before-point silent)
            (not (= previous-modified-tick (buffer-modified-tick)))))))

    (define (term-replace-by-expanded-history-before-point silent)
      "Expand directory stack reference before point."
      (save-excursion
        (let ((toend (- (line-end-position) (point)))
              (start (begin (term-bol #f) (point))))
          (while (begin
                   (skip-chars-forward "^!^" (- (line-end-position) toend))
                   (< (point) (- (line-end-position) toend)))
            (set!term-input-ring-index #f)
            (cond ((or (char=? (preceding-char) #\\)
                       (term-within-quotes start (point)))
                   (goto-char (+ (point) 1)))
                  ((looking-at "![0-9]+\\($\\|[^-]\\)")
                   (goto-char (match-end 0))
                   (message "Absolute reference cannot be expanded"))
                  ((looking-at "!-\\([0-9]+\\):?\\([0-9^$*-]+\\)?")
                   (let ((number (- (string-to-number
                                     (buffer-substring (match-beginning 1)
                                                       (match-end 1)))
                                    1)))
                     (if (<= number (ring-length (term-input-ring)))
                         (begin
                           (replace-match
                            (term-args (term-previous-input-string number)
                                       (match-beginning 2) (match-end 2))
                            #t #t)
                           (set!term-input-ring-index number)
                           (message "History item: %d" (+ number 1)))
                         (begin
                           (goto-char (match-end 0))
                           (message "Relative reference exceeds input history size")))))
                  ((or (looking-at "!!?:?\\([0-9^$*-]+\\)") (looking-at "!!"))
                   (replace-match
                    (term-args (term-previous-input-string 0)
                               (match-beginning 1) (match-end 1))
                    #t #t)
                   (message "History item: previous"))
                  ((looking-at
                    "!\\??\\({\\(.+\\)}\\|\\(\\sw+\\)\\):?\\([0-9^$*-]+\\)?")
                   (let* ((mb1 (match-beginning 1)) (me1 (match-end 1))
                          (mb2 (match-beginning 2)) (me2 (match-end 2))
                          (exp (buffer-substring (or mb2 mb1) (or me2 me1)))
                          (pref (if (save-match-data (looking-at "!\\?")) "" "^"))
                          (pos (save-match-data
                                 (term-previous-matching-input-string-position
                                  (concat pref (regexp-quote exp)) 1))))
                     (if (not pos)
                         (begin
                           (goto-char (match-end 0))
                           (or silent
                               (begin (message "Not found") (ding))))
                         (begin
                           (set!term-input-ring-index pos)
                           (replace-match
                            (term-args (ring-ref (term-input-ring) pos)
                                       (match-beginning 4) (match-end 4))
                            #t #t)
                           (message "History item: %d" (+ pos 1))))))
                  ((looking-at "\\^\\([^^]+\\)\\^?\\([^^]*\\)\\^?")
                   (let ((old (buffer-substring (match-beginning 1) (match-end 1)))
                         (new (buffer-substring (match-beginning 2) (match-end 2)))
                         (pos #f))
                     (replace-match (term-previous-input-string 0) #t #t)
                     (set! pos (point))
                     (goto-char (match-beginning 0))
                     (if (not (search-forward old pos #t))
                         (or silent (error "Not found"))
                         (begin
                           (replace-match new #t #t)
                           (message "History item: substituted")))))
                  (else
                   (goto-char (match-end 0))))))))

    (define-command (term-magic-space arg)
      "Expand input history references before point and insert ARG spaces."
      (interactive "p")
      (term-replace-by-expanded-history)
      (self-insert-command arg))

    (define (term-within-quotes beg end)
      "Return t if the number of quotes between BEG and END is odd."
      (let ((countsq (term-how-many-region "\\(^\\|[^\\]\\)'" beg end))
            (countdq (term-how-many-region "\\(^\\|[^\\]\\)\"" beg end)))
        (or (odd? countsq) (odd? countdq))))

    (define (term-how-many-region regexp beg end)
      "Return number of matches for REGEXP from BEG to END."
      (let ((count 0))
        (save-excursion
          (save-match-data
            (goto-char beg)
            (while (re-search-forward regexp end #t)
              (set! count (+ count 1)))))
        count))

    (define (term-args string begin end)
      (save-match-data
        (if (or (not begin) (null? begin))
            (term-arguments string 0 #f)
            (let* ((range (buffer-substring
                           (if (eq? (char-after begin) #\:) (+ begin 1) begin)
                           end))
                   (nth (cond ((string-match "^[*^]" range) 1)
                              ((string-match "^-" range) 0)
                              ((string-equal range "$") #f)
                              (else (string-to-number range))))
                   (mth (cond ((string-match "[-*$]$" range) #f)
                              ((string-match "-" range)
                               (string-to-number (substring range (match-end 0))))
                              (else nth))))
              (term-arguments string nth mth)))))

    (define (term-delim-arg arg)
      (if (null? (term-delimiter-argument-list))
          (list arg)
          (let ((args '())
                (pos 0)
                (len (%length arg)))
            (while (< pos len)
              (let ((char (elt arg pos))
                    (start pos))
                (if (memq char (term-delimiter-argument-list))
                    (while (and (< pos len) (= (elt arg pos) char))
                      (set! pos (+ pos 1)))
                    (while (and (< pos len)
                                (not (memq (elt arg pos)
                                           (term-delimiter-argument-list))))
                      (set! pos (+ pos 1))))
                (set! args (cons (substring arg start pos) args))))
            args)))

    (define (term-arguments string nth mth)
      "Return from STRING the NTH to MTH arguments."
      (let ((argpart "[^ \n\t\"'`]+\\|\\(\"[^\"]*\"\\|'[^']*'\\|`[^`]*`\\)")
            (args '()) (pos 0) (count 0) (beg #f) (str #f) (quotes #f))
        (while (and (or (not mth) (<= count mth))
                    (string-match argpart string pos))
          (if (and beg (= pos (match-beginning 0)))
              (begin
                (set! pos (match-end 0))
                (or quotes (set! quotes (match-beginning 1))))
              (begin
                (when beg
                  (set! str (substring string beg pos))
                  (set! args (if quotes (cons str args)
                                 (nconc (term-delim-arg str) args)))
                  (set! count (+ count 1)))
                (set! quotes (match-beginning 1))
                (set! beg (match-beginning 0))
                (set! pos (match-end 0)))))
        (when beg
          (set! str (substring string beg pos))
          (set! args (if quotes (cons str args)
                         (nconc (term-delim-arg str) args)))
          (set! count (+ count 1)))
        (let ((n (or nth (- count 1)))
              (m (if mth (- (- count mth) 1) 0)))
          (mapconcat identity (nthcdr n (reverse (nthcdr m args))) " "))))

    (define-command (term-send-input)
      "Send input to process."
      (interactive)
      (let ((proc (get-buffer-process (current-buffer))))
        (if (not proc)
            (error "Current buffer has no process")
            (let* ((pmark (process-mark proc))
                   (pmark-val (marker-position pmark))
                   (input-is-new (>= (point) pmark-val))
                   (intxt (if input-is-new
                              (begin (if (term-eol-on-send) (end-of-line))
                                     (buffer-substring pmark (point)))
                              ((term-get-old-input))))
                   (input (if (not (eq? (term-input-autoexpand) 'input))
                              intxt
                              (begin
                                (term-replace-by-expanded-history #t)
                                (buffer-substring pmark (point)))))
                   (history (if (not (eq? (term-input-autoexpand) 'history))
                                input
                                (begin
                                  (term-replace-by-expanded-history #t)
                                  (let ((copy (buffer-substring pmark (point))))
                                    (delete-region pmark (point))
                                    (insert input)
                                    copy)))))
              (when (term-pager-enabled)
                (save-excursion
                  (goto-char (process-mark proc))
                  (set!term-pager-count (term-current-row))))
              (when (and ((term-input-filter) history)
                         (or (not (term-input-ignoredups))
                             (not (ring-p (term-input-ring)))
                             (ring-empty-p (term-input-ring))
                             (not (string-equal (ring-ref (term-input-ring) 0)
                                                history))))
                (ring-insert (term-input-ring) history))
              (run-hook-with-args (term-input-filter-functions)
                                  (concat input "\n"))
              (set!term-input-ring-index #f)
              (set-marker (term-last-input-start) pmark)
              (set-marker (term-last-input-end) (point))
              (when input-is-new
                (when (marker-buffer (term-pending-delete-marker))
                  (delete-region (term-pending-delete-marker) pmark))
                (set-marker (term-pending-delete-marker) pmark-val)
                (set-marker (process-mark proc) (point)))
              (goto-char pmark)
              ((term-input-sender) proc input)))))

    (define (term-get-old-input-default)
      "Default for `term-get-old-input'."
      (save-excursion
        (beginning-of-line)
        (term-skip-prompt)
        (let ((beg (point)))
          (end-of-line)
          (buffer-substring beg (point)))))

    (define-command (term-copy-old-input)
      "Insert after prompt old input at point as new input to be edited."
      (interactive)
      (let ((input ((term-get-old-input)))
            (process (get-buffer-process (current-buffer))))
        (if (not process)
            (error "Current buffer has no process")
            (begin
              (goto-char (process-mark process))
              (insert input)))))

    (define (term-skip-prompt)
      "Skip past the text matching regexp `term-prompt-regexp'."
      (let ((eol (line-end-position)))
        (when (and (looking-at (term-prompt-regexp))
                   (<= (match-end 0) eol))
          (goto-char (match-end 0)))))

    (define (term-after-pmark-p)
      "Is point after the process output marker?"
      (let ((proc-pos (marker-position
                       (process-mark (get-buffer-process (current-buffer))))))
        (<= proc-pos (point))))

    (define (term-simple-send proc string)
      "Default function for sending to PROC input STRING."
      (term-send-string proc string)
      (term-send-string proc "\n"))

    (define-command (term-bol arg)
      "Go to the beginning of line, then skip past the prompt, if any."
      (interactive "P")
      (beginning-of-line)
      (when (null? arg) (term-skip-prompt)))

    (define-command (term-read-noecho prompt . args)
      "Read a single line of text from user without echoing, and return it."
      (interactive "sNonescaped text: ")
      (let ((stars (and (pair? args) (car args))))
        (make-obsolete 'term-read-noecho 'read-passwd "27.1")
        (let ((ans "")
              (c 0)
              (done #f))
          (while (not done)
            (if stars
                (message "%s%s" prompt (make-string (%length ans) #\*))
                (message "%s" prompt))
            (set! c (read-char-event))
            (let ((ci (if (char? c) (char->integer c) c)))
              (cond ((= ci 7) ;; C-g
                     (*quit-flag* #t)
                     (set! done #t))
                    ((or (= ci 13) (= ci 10) (= ci 27))
                     (set! done #t))
                    ((= ci 21)
                     (set! ans ""))
                    ((and (not (= ci 8)) (not (= ci 127)))
                     (set! ans (concat ans (char-to-string (integer->char ci)))))
                    ((> (%length ans) 0)
                     (set! ans (substring ans 0 (- (%length ans) 1)))))))
          (if (*quit-flag*)
              (begin
                (*quit-flag* #f)
                (message "Quit")
                (beep #t)
                #f)
              (begin
                (message "")
                ans)))))

    (define-command (term-send-invisible str . args)
      "Read a string without echoing."
      (interactive "P")
      (let ((proc (and (pair? args) (car args))))
        (when (not (string? str))
          (set! str (read-passwd "Non-echoed text: ")))
        (when (not proc)
          (set! proc (get-buffer-process (current-buffer))))
        (if (not proc)
            (error "Current buffer has no process")
            (begin
              (set!term-kill-echo-list
               (nconc (term-kill-echo-list) (cons str '())))
              (term-send-string proc str)
              (term-send-string proc "\n")))))

    (define (term-watch-for-password-prompt string)
      "Prompt in the minibuffer for password and send without echoing."
      (when (term-in-line-mode)
        (when (let ((case-fold-search #t))
                (parameterize ((*case-fold-search* #t))
                  (string-match (*comint-password-prompt-regexp*) string)))
          (run-at-time
           0 #f
           (lambda (current-buf)
             (with-current-buffer current-buf
               (term-send-invisible (read-passwd string))))
           (current-buffer)))))

    (define (term-send-string proc str)
      "Send to PROC the contents of STR as input."
      (let* ((len (%length str))
             (i (min len (term-input-chunk-size))))
        (process-send-string proc (substring str 0 i))
        (while (< i len)
          (let ((next-i (+ i (term-input-chunk-size))))
            (accept-process-output)
            (process-send-string proc (substring str i (min len next-i)))
            (set! i next-i)))))

    (define (term-send-region proc start end)
      "Send to PROC the region delimited by START and END."
      (term-send-string proc (buffer-substring start end)))

    (define-command (term-kill-output)
      "Kill all output from interpreter since last input."
      (interactive)
      (let ((pmark (process-mark (get-buffer-process (current-buffer)))))
        (kill-region (term-last-input-end) pmark)
        (goto-char pmark)
        (insert "*** output flushed ***\n")
        (set-marker pmark (point))))

    (define-command (term-show-output)
      "Display start of this batch of interpreter output at top of window."
      (interactive)
      (goto-char (term-last-input-end))
      (backward-char)
      (beginning-of-line)
      (set-window-start (selected-window) (point))
      (end-of-line))

    (define-command (term-interrupt-subjob)
      "Interrupt the current subjob."
      (interactive)
      (interrupt-process #f (term-ptyp)))

    (define-command (term-kill-subjob)
      "Send kill signal to the current subjob."
      (interactive)
      (kill-process #f (term-ptyp)))

    (define-command (term-quit-subjob)
      "Send quit signal to the current subjob."
      (interactive)
      (quit-process #f (term-ptyp)))

    (define-command (term-stop-subjob)
      "Stop the current subjob."
      (interactive)
      (stop-process #f (term-ptyp)))

    (define-command (term-continue-subjob)
      "Send CONT signal to process buffer's process group."
      (interactive)
      (continue-process #f (term-ptyp)))

    (define-command (term-kill-input)
      "Kill all text from last stuff output by interpreter to point."
      (interactive)
      (let* ((pmark (process-mark (get-buffer-process (current-buffer))))
             (p-pos (marker-position pmark)))
        (when (> (point) p-pos)
          (kill-region pmark (point)))))

    (define-command (term-delchar-or-maybe-eof arg)
      "Delete ARG characters forward, or send an EOF to process if at end of buffer."
      (interactive "p")
      (if (eobp)
          (process-send-eof)
          (delete-char arg)))

    (define-command (term-send-eof)
      "Send an EOF to the current buffer's process."
      (interactive)
      (process-send-eof))

    (define-command (term-backward-matching-input regexp n)
      "Search backward through buffer for match for REGEXP."
      (interactive (term-regexp-arg "Backward input matching (regexp): "))
      (let* ((re (concat (term-prompt-regexp) ".*" regexp))
             (pos (save-excursion (end-of-line (if (> n 0) 0 1))
                                  (when (re-search-backward re #f #t n)
                                    (point)))))
        (if (not pos)
            (begin (message "Not found") (ding))
            (begin
              (goto-char pos)
              (term-bol #f)))))

    (define-command (term-forward-matching-input regexp n)
      "Search forward through buffer for match for REGEXP."
      (interactive (term-regexp-arg "Forward input matching (regexp): "))
      (term-backward-matching-input regexp (- n)))

    (define-command (term-next-prompt n)
      "Move to end of Nth next prompt in the buffer."
      (interactive "p")
      (parameterize ((*paragraph-start* (term-prompt-regexp)))
        (end-of-line (if (> n 0) 1 0))
        (forward-paragraph n)
        (term-skip-prompt)))

    (define-command (term-previous-prompt n)
      "Move to end of Nth previous prompt in the buffer."
      (interactive "p")
      (term-next-prompt (- n)))

    (define (term-source-default previous-dir/file source-modes)
      (cond ((and (buffer-file-name) (memq (major-mode) source-modes))
             (cons (file-name-directory (buffer-file-name))
                   (file-name-nondirectory (buffer-file-name))))
            (previous-dir/file)
            (else
             (cons (default-directory) #f))))

    (define (term-check-source fname)
      (let ((buff (get-file-buffer fname)))
        (when (and buff
                   (buffer-modified-p buff)
                   (y-or-n-p (format "Save buffer %s first? "
                                     (buffer-name buff))))
          (with-current-buffer buff
            (save-buffer)))))

    (define (term-extract-string)
      "Return string around `point' that starts the current line or nil."
      (save-excursion
        (let* ((point-pos (point))
               (bol (line-beginning-position))
               (eol (line-end-position))
               (start (and (search-backward "\"" bol #t)
                           (+ (point) 1)))
               (end (begin (goto-char point-pos)
                           (and (search-forward "\"" eol #t)
                                (- (point) 1)))))
          (and start end
               (buffer-substring start end)))))

    (define (term-get-source prompt prev-dir/file source-modes mustmatch-p)
      (let* ((def (term-source-default prev-dir/file source-modes))
             (stringfile (term-extract-string))
             (sfile-p (and stringfile
                           (guard (e (#t #f)) (file-exists-p stringfile))
                           (not (file-directory-p stringfile))))
             (defdir (if sfile-p (file-name-directory stringfile) (car def)))
             (deffile (if sfile-p (file-name-nondirectory stringfile) (cdr def)))
             (ans (read-file-name (format-prompt prompt deffile)
                                  defdir
                                  (concat defdir (or deffile ""))
                                  mustmatch-p)))
        (list (expand-file-name (substitute-in-file-name ans)))))

    (define (term-proc-query proc str)
      (let* ((proc-buf (process-buffer proc))
             (proc-mark (process-mark proc)))
        (display-buffer proc-buf)
        (set-buffer proc-buf)
        (let ((proc-win (get-buffer-window proc-buf))
              (proc-pt (marker-position proc-mark)))
          (term-send-string proc str)
          (accept-process-output proc)
          (when (not (pos-visible-in-window-p proc-pt proc-win))
            (let ((opoint (window-point proc-win)))
              (set-window-point proc-win proc-mark)
              (sit-for 0)
              (if (not (pos-visible-in-window-p opoint proc-win))
                  (push-mark opoint)
                  (set-window-point proc-win opoint)))))))



    (define (term-horizontal-column)
      (- (term-current-column) (term-start-line-column)))

    (define (term-buffer-vertical-motion count)
      (cond ((= count 0)
             (move-to-column (* (term-width) (quotient (current-column)
                                                       (term-width))))
             0)
            ((> count 0)
             (let ((H #f)
                   (todo (+ count (quotient (current-column) (term-width)))))
               (end-of-line)
               (while (and (<= (begin
                                 (set! H (max (quotient (+ (current-column)
                                                           (term-width) -1)
                                                         (term-width)) 1))
                                 H)
                               todo)
                           (not (eobp)))
                 (set! todo (- todo H))
                 (forward-char)
                 (end-of-line))
               (if (and (>= todo H) (> todo 0))
                   (+ (- count todo) H -1)
                   (begin
                     (move-to-column (* todo (term-width)))
                     count))))
            (else
             (let ((H #f)
                   (todo (- count)))
               (while (and (<= (begin
                                 (set! H (max (quotient (+ (current-column)
                                                           (term-width) -1)
                                                         (term-width)) 1))
                                 H)
                               todo)
                           (begin (beginning-of-line) (not (bobp))))
                 (set! todo (- todo H))
                 (backward-char))
               (if (and (>= todo H) (> todo 0))
                   (+ count todo (- 1 H))
                   (begin
                     (move-to-column (* (- H todo 1) (term-width)))
                     count))))))

    (define (term-start-line-column)
      (cond ((term-start-line-column-value))
            ((let ((save-pos (point)))
               (term-vertical-motion 0)
               (set!term-start-line-column-value (current-column))
               (goto-char save-pos)
               (term-start-line-column)))))

    (define (term-current-column)
      (cond ((term-current-column-value))
            (else (set!term-current-column-value (current-column)))))

    (define (term-move-to-column column)
      (set!term-current-column-value column)
      (let ((line-end-position (line-end-position)))
        (move-to-column (term-current-column) #t)
        (when (> (point) line-end-position)
          (put-text-property line-end-position (point) 'font-lock-face 'default))))

    (define (term-move-columns delta)
      (term-move-to-column
       (max 0 (+ (term-current-column) delta))))

    (define (term-insert-char char count)
      (let ((old-point (point)))
        (insert-char char count)
        (put-text-property old-point (point) 'font-lock-face 'default)))

    (define (term-current-row)
      (cond ((term-current-row-value))
            (else
             (set!term-current-row-value
              (save-restriction
                (save-excursion
                  (narrow-to-region (term-home-marker) (point-max))
                  (- (term-vertical-motion -9999))))))))

    (define (term-adjust-current-row-cache delta)
      (when (term-current-row)
        (set!term-current-row-value
             (max 0 (+ (term-current-row) delta)))))

    (define (term-terminal-pos)
      (save-excursion
        (let ((save-col (term-current-column))
              (x #f) (y #f))
          (term-vertical-motion 0)
          (set! x (- save-col (current-column)))
          (set! y (term-vertical-motion (term-height)))
          (cons x y))))

    (define (term-handle-ansi-terminal-messages message)
      (while (string-match "\x1bAnSiT.+\n" message)
        (let* ((start (match-beginning 0))
               (command-code (elt message (+ start 6)))
               (argument
                (save-match-data
                  (substring message (+ start 8)
                             (string-match "\r?\n" message (+ start 8)))))
               (ignore #f))
          (set! message (replace-match "" #t #t message))
          (cond ((= command-code 99)
                 (set!term-ansi-at-dir argument))
                ((= command-code 104)
                 (set!term-ansi-at-host argument))
                ((= command-code 117)
                 (set!term-ansi-at-user argument))
                (else (set! ignore #t)))
          (if ignore
              #f
              (begin
                (set-buffer-local-value!
                 (current-buffer) 'default-directory
                 (file-name-as-directory
                  (if (and (string=? (term-ansi-at-host) (system-name))
                           (string=? (term-ansi-at-user) (user-login-name)))
                      (expand-file-name (term-ansi-at-dir))
                      (concat "/-:" (term-ansi-at-user) "@"
                              (term-ansi-at-host) ":" (term-ansi-at-dir)))))
                (if (string=? (term-ansi-at-host) (system-name))
                    #f
                    #f)))))
      message)

    (define term-control-seq-regexp
      (string-append
       "\\(?:[\x00-\x19\x1C-\x1F]\\|"
       "\x1a[^\n]+\n\\|"
       "\x1b\\(?:[DM78c]\\|"
       "AnSiT[^\n]+\n\\|"
       "\\][^\x00-\x07\x0e-\x1f\x7f]*\\(?:\x07\\|\x1b\\\\\\)?\\|"
       "\\[\\([\x30-\x3F]*\\)[\x20-\x2F]*[\x40-\x7E]\\)\\)"))

    (define term-control-seq-prefix-regexp "[\x1a\x1b]")
    (define term--osc-max-bytes (* 32 1024 1024))



    (define (term-emulate-terminal proc str)
      (when (buffer-live-p (process-buffer proc))
        (with-current-buffer (process-buffer proc)
          (let* ((i 0) (funny #f)
                 (decoded-substring #f)
                 (save-point #f) (save-marker #f) (win #f)
                 (selected (selected-window))
                 (last-win #f)
                 (str-length (%length str)))
            (save-selected-window
              (when (marker-buffer (term-pending-delete-marker))
                (delete-region (term-pending-delete-marker) (process-mark proc))
                (set-marker (term-pending-delete-marker) #f))
              (when (not (= (point) (%term-pos (process-mark proc))))
                (set! save-point (point-marker)))
              (set!term-vertical-motion-function
               (if (eq? (window-buffer (selected-window)) (current-buffer))
                   vertical-motion
                   term-buffer-vertical-motion))
              (set! save-marker (copy-marker (process-mark proc)))
              (goto-char (process-mark proc))
              (save-restriction
                (when (and (> (point-max) (%term-pos (process-mark proc)))
                           (term-in-line-mode))
                  (narrow-to-region (point-min) (process-mark proc)))
                (when (term-log-buffer)
                  (princ str (term-log-buffer)))
                (when (term-terminal-undecoded-bytes)
                  (set! str (concat (term-terminal-undecoded-bytes) str))
                  (set! str-length (%length str))
                  (set!term-terminal-undecoded-bytes #f))
                (while (< i str-length)
                  (set! funny (string-match term-control-seq-regexp str i))
                  (let ((ctl-params (and funny (match-string 1 str)))
                        (ctl-params-end (and funny (match-end 1)))
                        (ctl-end (if funny
                                     (match-end 0)
                                     (begin
                                       (set! funny (string-match
                                                    term-control-seq-prefix-regexp
                                                    str i))
                                       (if funny
                                           (set!term-terminal-undecoded-bytes
                                            (substring str funny))
                                           (set! funny str-length))
                                       (+ str-length 1)))))
                    (when (> funny i)
                      (when (term-do-line-wrapping)
                        (term-down 1 #t)
                        (term-move-to-column 0)
                        (set!term-do-line-wrapping #f))
                      (set! decoded-substring (substring str i funny))
                      ;; Insert a string, check how many columns we moved,
                      ;; then delete that many columns following point if
                      ;; not eob nor insert-mode.
                      (let ((old-column (term-horizontal-column))
                            (old-point (point))
                            (columns #f))
                        (unless (term-suppress-hard-newline)
                          (while (> (+ (%length decoded-substring) old-column)
                                    (term-width))
                            (let* ((here-length (- (term-width) old-column))
                                   (to-insert (substring decoded-substring
                                                         0 here-length)))
                              (set! decoded-substring
                                    (substring decoded-substring here-length))
                              (insert to-insert)
                              (set!term-current-column-value #f)
                              (delete-region (point) (line-end-position))
                              (if (term-auto-margins)
                                  (begin
                                    (term-move-to-column 0)
                                    (term-down 1 #t)
                                    (add-text-properties (- (point) 1) (point)
                                                         '(term-line-wrap #t
                                                           rear-nonsticky #t))
                                    (set! old-column 0))
                                  (begin
                                    (term-move-columns -1)
                                    (set! old-column (term-current-column)))))))
                        (insert decoded-substring)
                        (set!term-current-column-value (current-column))
                        (set! columns (- (term-current-column) old-column))
                        (when (not (or (eobp) (term-insert-mode)))
                          (let ((pos (point)))
                            (term-move-columns columns)
                            (delete-region pos (point))
                            (set!term-current-column-value #f)))
                        (when (term-insert-mode)
                          (let ((pos (point)))
                            (end-of-line)
                            (when (> (current-column) (term-width))
                              (delete-region (- (point)
                                                (- (current-column) (term-width)))
                                             (point)))
                            (goto-char pos)))
                        (put-text-property old-point (point)
                                           'font-lock-face (term-current-face)))
                      (when (= (term-current-column) (term-width))
                        (term-move-columns -1)
                        (when (term-auto-margins)
                          (set!term-do-line-wrapping (point))))
                      (set!term-current-column-value #f)
                      (set! i funny))
                    (let ((c (and (<= ctl-end str-length) (elt str i))))
                      (cond
                       ((not (number? c)) #f)
                       ((= c 9)
                        (let ((col (term-current-column)))
                          (term-move-to-column
                           (min (- (term-width) 1)
                                (+ col 8 (- (mod col 8)))))))
                       ((= c 13)
                        (term-vertical-motion 0)
                        (set!term-current-column-value (term-start-line-column)))
                       ((= c 10)
                        (unless (and (term-kill-echo-list)
                                     (term-check-kill-echo-list))
                          (term-down 1 #t)))
                       ((= c 8)
                        (term-move-columns -1))
                       ((= c 7)
                        (beep #t))
                       ((= c 26)
                        (funcall (term-command-function)
                                 (substring str (+ i 1)
                                            (- ctl-end
                                               (if (= (elt str (- ctl-end 2))
                                                          #\return)
                                                   2 1)))))
                       ((= c 27)
                        (let ((c2 (elt str (+ i 1))))
                          (cond
                           ((= c2 91)
                            (when (eqv? ctl-params-end (- ctl-end 1))
                              (let* ((private (string-prefix-p "?" ctl-params))
                                     (params-str
                                      (if private (substring ctl-params 1)
                                          ctl-params)))
                                (term-handle-ansi-escape
                                 proc
                                 (mapcar string-to-number
                                         (split-string params-str ";"))
                                 (elt str (- ctl-end 1))
                                 private))))
                           ((= c2 93)
                            (let* ((seq-str (substring str (+ i 2) ctl-end))
                                   (m (string-match
                                       "\\`\\(\\([0-9A-Za-z]+\\);\\)?.*?\\(\x07\\|\x1b\\\\\\)?\\'"
                                       seq-str)))
                              (if m
                                  (let ((code (match-string 2 seq-str))
                                        (text-start (match-end 1))
                                        (end-mark (match-beginning 3)))
                                    (when (and code end-mark)
                                      (let* ((cell (or (assoc-string
                                                        code (term-osc-handlers))
                                                       (assoc-string
                                                        code (ansi-osc-handlers)))))
                                        (when cell
                                          (let ((func (cdr cell)))
                                            (with-demoted-errors "term OSC error: %S"
                                              (funcall
                                               func code
                                               (substring seq-str text-start
                                                          end-mark)))))))
                                    (when (and (not end-mark)
                                               (>= ctl-end str-length)
                                               (< (- ctl-end i)
                                                  term--osc-max-bytes))
                                      (set!term-terminal-undecoded-bytes
                                       (substring str i))))
                                  #f))
                            (set! i ctl-end))
                           ((= c2 68)
                            (term-handle-deferred-scroll)
                            (term-down 1 #t))
                           ((= c2 77)
                            (if (or (< (term-current-row) (term-scroll-start))
                                    (>= (- (term-current-row) 1)
                                        (term-scroll-start)))
                                (term-down -1)
                                (term-down -1 #t)))
                           ((= c2 55)
                            (term-handle-deferred-scroll)
                            (set!term-saved-cursor
                             (list (term-current-row)
                                   (term-horizontal-column)
                                   (term-ansi-current-bg-color)
                                   (term-ansi-current-bold)
                                   (term-ansi-current-faint)
                                   (term-ansi-current-italic)
                                   (term-ansi-current-underline)
                                   (term-ansi-current-slow-blink)
                                   (term-ansi-current-fast-blink)
                                   (term-ansi-current-color)
                                   (term-ansi-current-invisible)
                                   (term-ansi-current-reverse)
                                   (term-current-face))))
                           ((= c2 56)
                            (when (term-saved-cursor)
                              (term-goto (nth 0 (term-saved-cursor))
                                         (nth 1 (term-saved-cursor)))
                              (set!term-ansi-current-bg-color (nth 2 (term-saved-cursor)))
                              (set!term-ansi-current-bold (nth 3 (term-saved-cursor)))
                              (set!term-ansi-current-faint (nth 4 (term-saved-cursor)))
                              (set!term-ansi-current-italic (nth 5 (term-saved-cursor)))
                              (set!term-ansi-current-underline (nth 6 (term-saved-cursor)))
                              (set!term-ansi-current-slow-blink (nth 7 (term-saved-cursor)))
                              (set!term-ansi-current-fast-blink (nth 8 (term-saved-cursor)))
                              (set!term-ansi-current-color (nth 9 (term-saved-cursor)))
                              (set!term-ansi-current-invisible (nth 10 (term-saved-cursor)))
                              (set!term-ansi-current-reverse (nth 11 (term-saved-cursor)))
                              (set!term-current-face (nth 12 (term-saved-cursor)))))
                           ((= c2 99)
                            (term-reset-terminal))
                           ((= c2 65)
                            (term-handle-ansi-terminal-messages
                             (substring str i ctl-end)))
                           (else #f))))
                       (else #f)))
                    (unless (eq? (term-do-line-wrapping) (point))
                      (set!term-do-line-wrapping #f))
                    (if (term-handling-pager)
                        (begin
                          (if (> (mod (current-column) (term-width)) 0)
                              (set!term-terminal-undecoded-bytes (substring str i))
                              (begin
                                (if (= i 0)
                                    (set!term-terminal-undecoded-bytes
                                     (concat "\r" (substring str i)))
                                    (begin
                                      (set!term-terminal-undecoded-bytes
                                       (substring str (- i 1)))
                                      (string-set!
                                       (term-terminal-undecoded-bytes) 0 #\return)))
                                (goto-char (point-max))))
                          (set!term-pager-old-filter (process-filter proc))
                          (set-process-filter proc (*term-pager-filter*))
                          (set! i str-length))
                        (set! i ctl-end)))))
                (when (>= (term-current-row) (term-height))
                  (term-handle-deferred-scroll))
                (set-marker (process-mark proc) (point))
                (when (string? decoded-substring)
                  (term-watch-for-password-prompt decoded-substring))
                (when save-point
                  (goto-char save-point)
                  (set-marker save-point #f))
                (when (and (term-pending-frame)
                           (eq? (window-buffer selected) (current-buffer)))
                  (term-display-line (car (term-pending-frame))
                                     (cdr (term-pending-frame)))
                  (set!term-pending-frame #f))
                (set! win selected)
                (while (window-minibuffer-p win)
                  (set! win (next-window win #f #t)))
                (set! last-win win)
                (while (begin
                         (set! win (next-window win #f #t))
                         (when (eq? (window-buffer win) (process-buffer proc))
                           (let ((scroll (term-scroll-to-bottom-on-output)))
                             (select-window win #t)
                             (when (or (= (point) (%term-pos save-marker))
                                       (eq? scroll #t) (eq? scroll 'all)
                                       (and (eq? selected win)
                                            (or (eq? scroll 'this)
                                                (not save-point)))
                                       (and (eq? scroll 'others)
                                            (not (eq? selected win))))
                               (when (term-scroll-snap-to-bottom)
                                 (goto-char (term-home-marker))
                                 (recenter 0))
                               (goto-char (process-mark proc))
                               (if (not (pos-visible-in-window-p (point) win))
                                   (recenter -1)))
                             (when (and (term-scroll-show-maximum-output)
                                        (>= (point) (%term-pos (process-mark proc)))
                                        (or (term-scroll-snap-to-bottom)
                                            (not (pos-visible-in-window-p
                                                  (point-max) win))))
                               (save-excursion
                                 (goto-char (point-max))
                                 (recenter -1)))))
                         (not (eq? win last-win))))
                (when (> (term-buffer-maximum-size) 0)
                  (save-excursion
                    (goto-char (process-mark (get-buffer-process (current-buffer))))
                    (forward-line (- (term-buffer-maximum-size)))
                    (beginning-of-line)
                    (delete-region (point-min) (point))))
                (set-marker save-marker #f)))
            (when (get-buffer-window (current-buffer))
              (redisplay-frames!)))))

    (define-command (term-set-goto-process-mark)
      "Set `term-goto-process-mark'."
      (interactive)
      (set!term-goto-process-mark
           (and (term-char-mode-point-at-process-mark)
                (eq? (point) (marker-position (term-process-mark))))))

    (define-command (term-goto-process-mark-maybe)
      "Move point to the term buffer's process mark upon keyboard input."
      (interactive)
      (when (term-goto-process-mark)
        (unless (or (mouse-event-p (*last-command-event*))
                    (memq (event-basic-type (*last-command-event*))
                          '(wheel-down wheel-up)))
          (goto-char (term-process-mark)))))

    (define (term-process-mark)
      "The current `process-mark' for the term buffer process."
      (process-mark (get-buffer-process (current-buffer))))

    (define (term-handle-deferred-scroll)
      (let ((count (- (term-current-row) (term-height))))
        (when (>= count 0)
          (save-excursion
            (goto-char (term-home-marker))
            (term-vertical-motion (+ count 1))
            (set-marker (term-home-marker) (point))
            (set!term-current-row-value (term--last-line))))))

    (define (term-reset-terminal)
      "Reset the terminal, delete all the content and set the face to the default one."
      (erase-buffer)
      (term-ansi-reset)
      (set!term-current-row-value 0)
      (set!term-current-column-value 1)
      (term--reset-scroll-region)
      (set!term-insert-mode #f)
      (set!term-auto-margins #t))

    (define (term--color-as-hex for-foreground)
      "Return the current ANSI color as a hexadecimal color string."
      (let ((color (if for-foreground (term-ansi-current-color)
                       (term-ansi-current-bg-color))))
        (if color
            (or (ansi-color--code-as-hex (- color 1))
                (begin
                  (and (*ansi-color-bold-is-bright*) (term-ansi-current-bold)
                       (<= 1 color 8)
                       (set! color (+ color 8)))
                  (if for-foreground
                      (face-foreground (elt ansi-term-color-vector color)
                                       #f 'default)
                      (face-background (elt ansi-term-color-vector color)
                                       #f 'default))))
            #f)))

    (define (term-handle-colors-array parameter)
      (term--handle-colors-list (list parameter)))

    (define (term--handle-colors-list parameters)
      (while (pair? parameters)
        (let ((param (car parameters)))
          (set! parameters (cdr parameters))
          (cond
           ((eqv? param 1) (set!term-ansi-current-bold #t))
           ((eqv? param 2) (set!term-ansi-current-faint #t))
           ((eqv? param 3) (set!term-ansi-current-italic #t))
           ((eqv? param 4) (set!term-ansi-current-underline #t))
           ((eqv? param 5) (set!term-ansi-current-slow-blink #t))
           ((eqv? param 6) (set!term-ansi-current-fast-blink #t))
           ((eqv? param 7) (set!term-ansi-current-reverse #t))
           ((eqv? param 8) (set!term-ansi-current-invisible #t))
           ((eqv? param 21) (set!term-ansi-current-bold #f))
           ((eqv? param 22) (set!term-ansi-current-bold #f)
            (set!term-ansi-current-faint #f))
           ((eqv? param 23) (set!term-ansi-current-italic #f))
           ((eqv? param 24) (set!term-ansi-current-underline #f))
           ((eqv? param 25) (set!term-ansi-current-slow-blink #f)
            (set!term-ansi-current-fast-blink #f))
           ((eqv? param 27) (set!term-ansi-current-reverse #f))
           ((and (number? param) (<= 30 param 37))
            (set!term-ansi-current-color (- param 29)))
           ((and (number? param) (<= 90 param 97))
            (set!term-ansi-current-color (- param 81)))
           ((eqv? param 38)
            (let ((mode (and (pair? parameters) (car parameters))))
              (set! parameters (if (pair? parameters) (cdr parameters) '()))
              (cond
               ((eqv? mode 5)
                (if (pair? parameters)
                    (begin
                      (set!term-ansi-current-color (car parameters))
                      (set! parameters (cdr parameters))
                      (set!term-ansi-current-color
                       (+ (term-ansi-current-color) 1)))
                    (term-ansi-reset)))
               ((eqv? mode 2)
                (let ((color (+ 1 256)) (i 16) (ok #t))
                  (while (and (>= i 0) ok)
                    (if (pair? parameters)
                        (begin
                          (set! color (+ color (* (car parameters) (ash 1 i))))
                          (set! parameters (cdr parameters))
                          (set! i (- i 8)))
                        (begin (set! ok #f) (term-ansi-reset))))
                  (if (and ok (> color (+ 1 256 #xFFFFFF)))
                      (term-ansi-reset)
                      (set!term-ansi-current-color color))))
               (else (term-ansi-reset)))))
           ((eqv? param 39) (set!term-ansi-current-color #f))
           ((and (number? param) (<= 40 param 47))
            (set!term-ansi-current-bg-color (- param 39)))
           ((and (number? param) (<= 100 param 107))
            (set!term-ansi-current-bg-color (- param 91)))
           ((eqv? param 48)
            (let ((mode (and (pair? parameters) (car parameters))))
              (set! parameters (if (pair? parameters) (cdr parameters) '()))
              (cond
               ((eqv? mode 5)
                (if (pair? parameters)
                    (begin
                      (set!term-ansi-current-bg-color (car parameters))
                      (set! parameters (cdr parameters))
                      (set!term-ansi-current-bg-color
                       (+ (term-ansi-current-bg-color) 1)))
                    (term-ansi-reset)))
               ((eqv? mode 2)
                (let ((color (+ 1 256)) (i 16) (ok #t))
                  (while (and (>= i 0) ok)
                    (if (pair? parameters)
                        (begin
                          (set! color (+ color (* (car parameters) (ash 1 i))))
                          (set! parameters (cdr parameters))
                          (set! i (- i 8)))
                        (begin (set! ok #f) (term-ansi-reset))))
                  (if (and ok (> color (+ 1 256 #xFFFFFF)))
                      (term-ansi-reset)
                      (set!term-ansi-current-bg-color color))))
               (else (term-ansi-reset)))))
           ((eqv? param 49) (set!term-ansi-current-bg-color #f))
           (else (term-ansi-reset)))))
      (let ((fg #f) (bg #f))
        (if (term-ansi-current-invisible)
            (begin
              (set! bg (term--color-as-hex (term-ansi-current-reverse)))
              (set! fg bg))
            (begin
              (set! fg (term--color-as-hex #t))
              (set! bg (term--color-as-hex #f))))
        (set!term-current-face
         (append
          (if fg (list ':foreground fg) '())
          (if bg (list ':background bg) '())
          (if (and (term-ansi-current-reverse)
                   (not (term-ansi-current-invisible)))
              (list ':inverse-video (term-ansi-current-reverse))
              '())))
        (set!term-current-face
         (cons (term-current-face)
               (append
                (if (term-ansi-current-bold) '(term-bold) '())
                (if (term-ansi-current-faint) '(term-faint) '())
                (if (term-ansi-current-italic) '(term-italic) '())
                (if (term-ansi-current-underline) '(term-underline) '())
                (if (term-ansi-current-slow-blink) '(term-slow-blink) '())
                (if (term-ansi-current-fast-blink) '(term-fast-blink) '()))))))

    (define (term-handle-ansi-escape proc params char . args)
      (let ((private (and (pair? args) (car args))))
        (cond
         ((and private (not (memq char '(#\h #\l))))
          #f)
         ((= char 72)
          (term-goto
           (- (max 1 (min (or (nth 0 params) 0) (term-height))) 1)
           (- (max 1 (min (or (nth 1 params) 0) (term-width))) 1)))
         ((= char 65)
          (term-handle-deferred-scroll)
          (let ((tcr (term-current-row))
                (scroll-amount (car params)))
            (term-down
             (if (< (- tcr scroll-amount) (term-scroll-start))
                 (- (term-scroll-start) tcr)
                 (if (>= scroll-amount tcr)
                     (- tcr)
                     (- (max 1 scroll-amount))))
             #t)))
         ((= char 66)
          (let ((tcr (term-current-row))
                (scroll-amount (car params)))
            (unless (>= tcr (term-scroll-end))
              (term-down (min (- (term-scroll-end) tcr) (max 1 scroll-amount)) #t))))
         ((= char 67)
          (term-move-columns
           (max 1 (if (>= (+ (car params) (term-current-column))
                          (term-width))
                      (- (term-width) (term-current-column) 1)
                      (car params)))))
         ((= char 68)
          (term-move-columns (- (max 1 (car params)))))
         ((= char 71)
          (term-move-columns
           (- (max 0 (- (min (term-width) (car params)) 1))
              (term-current-column))))
         ((= char 74)
          (term-erase-in-display (car params)))
         ((= char 75)
          (term-erase-in-line (car params)))
         ((= char 76)
          (term-insert-lines (max 1 (car params))))
         ((= char 77)
          (term-delete-lines (max 1 (car params))))
         ((= char 80)
          (term-delete-chars (max 1 (car params))))
         ((= char 64)
          (term-insert-spaces (max 1 (car params))))
         ((= char 104)
          (cond ((eqv? (car params) 4)
                 (set!term-insert-mode #t))
                ((and private (eqv? (car params) 7))
                 (set!term-auto-margins #t))
                ((eqv? (car params) 47)
                 (term-switch-to-alternate-sub-buffer #t))))
         ((= char 108)
          (cond ((eqv? (car params) 4)
                 (set!term-insert-mode #f))
                ((and private (eqv? (car params) 7))
                 (set!term-auto-margins #f))
                ((eqv? (car params) 47)
                 (term-switch-to-alternate-sub-buffer #f))))
         ((= char 109)
          (term--handle-colors-list params))
         ((= char 110)
          (term-handle-deferred-scroll)
          (process-send-string
           proc
           (format "\x1b[%s;%sR"
                   (+ (term-current-row) 1)
                   (+ (term-horizontal-column) 1))))
         ((= char 114)
          (term-set-scroll-region
           (- (or (nth 0 params) 0) 1)
           (- (or (nth 1 params) 0) 1)))
         (else #f))))



    (define (term-switch-to-alternate-sub-buffer set)
      (term-handle-deferred-scroll)
      (when (eq? set (not (term-using-alternate-sub-buffer)))
        (cond
         (set
          (goto-char (point-max))
          (if (not (eq? (preceding-char) #\newline))
              (term-insert-char #\newline 1))
          (set!term-scroll-with-delete #t)
          (set!term-saved-home-marker (copy-marker (term-home-marker)))
          (set-marker (term-home-marker) (point)))
         (else
          (set!term-scroll-with-delete
               (not (and (= (term-scroll-start) 0)
                         (= (term-scroll-end) (term--last-line)))))
          (goto-char (point-max))
          (when (term-clear-full-screen-programs)
            (delete-region (term-home-marker) (point))
            (set-marker (term-home-marker) (term-saved-home-marker)))
          (set-marker (term-saved-home-marker) #f)
          (set!term-saved-home-marker #f)))
        (set!term-start-line-column-value #f)
        (set!term-current-column-value #f)
        (set!term-current-row-value #f)
        (term-handle-deferred-scroll)))

    (define (term-command-hook string)
      (cond ((equal? string "")
             #t)
            ((= (aref string 0) 26)
             (let* ((first-colon (string-search ":" string 1))
                    (second-colon (string-search ":" string (+ first-colon 1)))
                    (filename (substring string 1 first-colon))
                    (fileline (string-to-number
                               (substring string (+ first-colon 1) second-colon))))
               (set!term-pending-frame (cons filename fileline))))
            ((= (aref string 0) #\/) 
             (cd (substring string 1)))
            (else #f)))

    (define (term-display-line true-file line)
      (term-display-buffer-line (find-file-noselect true-file) line))

    (define (term-display-buffer-line buffer line)
      (let* ((window (display-buffer buffer #t))
             (pos #f))
        (with-current-buffer buffer
          (save-restriction
            (widen)
            (goto-char (point-min))
            (forward-line (- line 1))
            (set! pos (point))
            (set! overlay-arrow-string "=>")
            (or overlay-arrow-position
                (set! overlay-arrow-position (make-marker)))
            (set-marker overlay-arrow-position (point) (current-buffer)))
          (cond ((or (< pos (point-min)) (> pos (point-max)))
                 (widen)
                 (goto-char pos))))
        (set-window-point window overlay-arrow-position)))

    (define (term-goto-home)
      (term-handle-deferred-scroll)
      (goto-char (term-home-marker))
      (set!term-current-row-value 0)
      (set!term-current-column-value (current-column))
      (set!term-start-line-column-value (term-current-column)))

    (define (term-goto row col)
      (term-handle-deferred-scroll)
      (cond ((and (term-current-row) (>= row (term-current-row)))
             (term-vertical-motion 0)
             (set!term-current-column-value (term-start-line-column))
             (set! row (- row (term-current-row))))
            (else
             (term-goto-home)))
      (term-down row)
      (term-move-columns col))

    (define (term-process-pager)
      (set!term-pager-old-local-map (current-local-map))
      (use-local-map term-pager-break-map)
      (set!term-old-mode-line-format
           (buffer-local-value (current-buffer) 'mode-line-format #f))
      (set-buffer-local-value!
       (current-buffer) 'mode-line-format
       (list "--  **MORE**  "
             'mode-line-buffer-identification
             " [Type ? for help] "
             "%-"))
      (force-mode-line-update))

    (define-command (term-pager-line lines)
      (interactive "p")
      (let* ((moved (vertical-motion (+ lines 1)))
             (deficit (- lines moved)))
        (when (> moved lines)
          (backward-char))
        (cond ((<= deficit 0)
               (recenter (term--last-line)))
              (else (term-pager-continue deficit)))))

    (define-command (term-pager-page arg)
      "Proceed past the **MORE** break, allowing the next page of output to appear."
      (interactive "p")
      (term-pager-line (* arg (term-height))))

    (define-command (term-pager-bob)
      (interactive)
      (goto-char (point-min))
      (when (= (vertical-motion (term-height)) (term-height))
        (backward-char))
      (recenter (term--last-line)))

    (define-command (term-pager-eob)
      (interactive)
      (goto-char (term-home-marker))
      (recenter 0)
      (goto-char (process-mark (get-buffer-process (current-buffer)))))

    (define-command (term-pager-back-line lines)
      (interactive "p")
      (vertical-motion (- 1 lines))
      (if (not (bobp))
          (backward-char)
          (begin
            (beep)
            (vertical-motion (term-height))
            (backward-char)))
      (recenter (term--last-line)))

    (define-command (term-pager-back-page arg)
      (interactive "p")
      (term-pager-back-line (* arg (term-height))))

    (define-command (term-pager-discard)
      (interactive)
      (set!term-terminal-undecoded-bytes "")
      (interrupt-process #f #t)
      (term-pager-continue (term-height)))

    (define-command (term-pager-disable)
      (interactive)
      (if (term-handling-pager)
          (term-pager-continue #f)
          (set!term-pager-count #f))
      (term-update-mode-line))

    (define-command (term-pager-enable)
      (interactive)
      (or (term-pager-enabled)
          (set!term-pager-count 0))
      (term-update-mode-line))

    (define-command (term-pager-toggle)
      (interactive)
      (if (term-pager-enabled) (term-pager-disable) (term-pager-enable)))

    (define-command (term-pager-help)
      "Provide help on commands available in a terminal-emulator **MORE** break."
      (interactive)
      (message "Terminal-emulator pager break help...")
      (sit-for 0)
      (with-electric-help
       (lambda ()
         (princ (substitute-command-keys
                 "\\<term-pager-break-map>\
Terminal-emulator MORE break.\n\
Type one of the following keys:\n\n\
\\[term-pager-page]\t\tMove forward one page.\n\
\\[term-pager-line]\t\tMove forward one line.\n\
\\[universal-argument] N \\[term-pager-page]\tMove N pages forward.\n\
\\[universal-argument] N \\[term-pager-line]\tMove N lines forward.\n\
\\[universal-argument] N \\[term-pager-back-line]\tMove N lines back.\n\
\\[universal-argument] N \\[term-pager-back-page]\t\tMove N pages back.\n\
\\[term-pager-bob]\t\tMove to the beginning of the buffer.\n\
\\[term-pager-eob]\t\tMove to the end of the buffer.\n\
\\[term-pager-discard]\t\tKill pending output and kill process.\n\
\\[term-pager-disable]\t\tDisable PAGER handling.\n\n\
\\{term-pager-break-map}\n\
Any other key is passed through to the program
running under the terminal emulator and disables pager processing until
all pending output has been dealt with."))
         #f)))

    (define (term-pager-continue new-count)
      (let ((process (get-buffer-process (current-buffer))))
        (use-local-map (term-pager-old-local-map))
        (set!term-pager-old-local-map #f)
        (set-buffer-local-value!
         (current-buffer) 'mode-line-format (term-old-mode-line-format))
        (force-mode-line-update)
        (set!term-pager-count new-count)
        (set-process-filter process (term-pager-old-filter))
        (funcall (term-pager-old-filter) process "")
        (continue-process process)))

    (define (term-handle-scroll down)
      (let ((scroll-needed
             (- (+ (term-current-row) down)
                (if (< down 0) (term-scroll-start) (term-scroll-end)))))
        (when (or (and (< down 0) (< scroll-needed 0))
                  (and (> down 0) (> scroll-needed 0)))
          (let ((save-point (point-marker)) (save-top #f))
            (goto-char (term-home-marker))
            (cond ((term-scroll-with-delete)
                   (if (< down 0)
                       (begin
                         (term-vertical-motion (term-scroll-end))
                         (end-of-line)
                         (set! save-top (point))
                         (term-vertical-motion scroll-needed)
                         (end-of-line)
                         (delete-region save-top (point))
                         (goto-char save-point)
                         (set! down (- scroll-needed down))
                         (term-vertical-motion down))
                       (begin
                         (term-vertical-motion (term-scroll-start))
                         (set! save-top (point))
                         (term-vertical-motion scroll-needed)
                         (delete-region save-top (point))
                         (goto-char save-point)
                         (term-vertical-motion down)
                         (term-adjust-current-row-cache (- scroll-needed))))
                   (set!term-current-column-value #f)
                   (term-insert-char #\newline (abs scroll-needed)))
                  ((and (number? (term-pager-count))
                        (< (begin
                             (set!term-pager-count (- (term-pager-count) down))
                             (term-pager-count))
                           0))
                   (set! down 0)
                   (term-process-pager))
                  (else
                   (term-adjust-current-row-cache (- scroll-needed))
                   (term-vertical-motion scroll-needed)
                   (set-marker (term-home-marker) (point))))
            (goto-char save-point)
            (set-marker save-point #f))))
      down)

    (define (term-down down . args)
      "Move down DOWN screen lines vertically."
      (let ((check-for-scroll (and (pair? args) (car args)))
            (start-column (term-horizontal-column)))
        (when (and check-for-scroll (or (term-scroll-with-delete)
                                        (term-pager-count)))
          (set! down (term-handle-scroll down)))
        (unless (and (= (term-current-row) 0) (< down 0))
          (term-adjust-current-row-cache down)
          (when (or (not (= (point) (point-max))) (< down 0))
            (set! down (- down (term-vertical-motion down)))))
        (cond ((>= down 0)
               (term-insert-char #\newline down)
               (set!term-current-column-value 0)
               (set!term-start-line-column-value 0))
              (else
               (when (= (term-current-row) 0)
                 (save-excursion (term-insert-char #\newline (- down)))
                 (save-excursion
                   (let ((p #f))
                     (forward-line (term-height))
                     (set! p (point))
                     (forward-line (- down))
                     (delete-region p (point)))))
               (set!term-current-column-value 0)
               (set!term-start-line-column-value (current-column))))
        (when start-column
          (term-move-columns start-column))))

    (define (term-unwrap-line)
      (when (not (bolp))
        (let ((old-point (point)))
          (insert-before-markers #\newline)
          (add-text-properties old-point (point)
                               '(term-line-wrap #t rear-nonsticky #t)))))

    (define (term-erase-in-line kind)
      (when (>= kind 1)
        (let ((cols (term-horizontal-column)) (saved-point (point)))
          (term-vertical-motion 0)
          (delete-region (point) saved-point)
          (term-insert-char #\space cols)))
      (when (not (eqv? kind 1))
        (let ((saved-point (point))
              (wrapped (and (= (term-horizontal-column) 0)
                            (not (= (term-current-column) 0)))))
          (term-vertical-motion 1)
          (unless (and (eq? saved-point (- (point) 1))
                       (eq? (char-before) #\newline)
                       (not wrapped))
            (let ((deletion-point (point)))
              (when wrapped
                (insert-before-markers #\space))
              (insert-before-markers #\newline)
              (delete-region saved-point deletion-point)))
          (put-text-property saved-point (point) 'font-lock-face 'default)
          (goto-char saved-point))))

    (define (term-erase-in-display kind)
      "Erase (that is blank out) part of the window."
      (term-handle-deferred-scroll)
      (cond ((eqv? kind 0)
             (let ((need-unwrap (bolp)))
               (delete-region (point) (point-max))
               (when need-unwrap (term-unwrap-line))))
            (else
             (let ((row (term-current-row))
                   (col (term-horizontal-column))
                   (start-region (term-home-marker))
                   (end-region (if (eqv? kind 1) (point) (point-max))))
               (delete-region start-region end-region)
               (term-unwrap-line)
               (when (eqv? kind 1)
                 (term-insert-char #\newline row))
               (set!term-current-column-value #f)
               (set!term-current-row-value #f)
               (term-goto row col)))))

    (define (term-delete-chars count)
      (let ((save-point (point)))
        (term-vertical-motion 1)
        (term-unwrap-line)
        (goto-char save-point)
        (move-to-column (+ (term-current-column) count) #t)
        (delete-region save-point (point))))

    (define (term-insert-spaces count)
      (let ((save-point (point)) (save-eol #f) (pnt-at-eol #f))
        (term-vertical-motion 1)
        (when (bolp) (backward-char))
        (set! save-eol (point))
        (set! pnt-at-eol (line-end-position))
        (move-to-column (+ (term-start-line-column)
                           (- (term-width) count)) #t)
        (when (>= (point) pnt-at-eol)
          (put-text-property pnt-at-eol (point) 'font-lock-face 'default))
        (when (> save-eol (point))
          (delete-region (point) save-eol))
        (goto-char save-point)
        (term-insert-char #\space count)
        (goto-char save-point)))

    (define (term-delete-lines lines)
      (let ((start (point))
            (save-current-column (term-current-column))
            (save-start-line-column (term-start-line-column))
            (save-current-row (term-current-row)))
        (when (> (+ save-current-row lines) (+ (term-scroll-end) 1))
          (set! lines (- lines (- (+ save-current-row lines)
                                  (+ (term-scroll-end) 1)))))
        (term-down lines)
        (delete-region start (point))
        (term-down (- (+ (term-scroll-end) 1) save-current-row lines))
        (term-insert-char #\newline lines)
        (set!term-current-column-value save-current-column)
        (set!term-start-line-column-value save-start-line-column)
        (set!term-current-row-value save-current-row)
        (goto-char start)))

    (define (term-insert-lines lines)
      (let ((start (point))
            (start-deleted #f)
            (save-current-column (term-current-column))
            (save-start-line-column (term-start-line-column))
            (save-current-row (term-current-row)))
        (if (< save-current-row (term-scroll-start))
            (begin
              (set! lines (- lines (- (term-scroll-start) save-current-row)))
              (term-down (- (term-scroll-start) save-current-row))
              (set! start (point)))
            (begin
              (when (> (+ save-current-row lines) (+ (term-scroll-end) 1))
                (set! lines (- lines (- (+ save-current-row lines)
                                        (+ (term-scroll-end) 1)))))
              (term-down (- (+ (term-scroll-end) 1) save-current-row lines))))
        (set! start-deleted (point))
        (term-down lines)
        (delete-region start-deleted (point))
        (goto-char start)
        (set!term-current-column-value save-current-column)
        (set!term-start-line-column-value save-start-line-column)
        (set!term-current-row-value save-current-row)
        (term-insert-char #\newline lines)
        (goto-char start)))

    (define-command (term-start-output-log name)
      "Record raw inferior process output in a buffer."
      (interactive (list (if (term-log-buffer)
                             #f
                             (read-buffer "Record output in buffer: "
                                          (format "%s output-log"
                                                  (buffer-name (current-buffer)))
                                          #f))))
      (if (or (not name) (equal? name ""))
          (begin
            (set!term-log-buffer #f)
            (message "Output logging off."))
          (begin
            (if (get-buffer name)
                #f
                (with-current-buffer (get-buffer-create name)
                  (fundamental-mode)
                  (buffer-disable-undo (current-buffer))
                  (erase-buffer)))
            (set!term-log-buffer (get-buffer name))
            (message "Recording terminal emulator output into buffer \"%s\""
                     (buffer-name (term-log-buffer))))))

    (define-command (term-stop-output-log)
      "Discontinue raw inferior process logging."
      (interactive)
      (term-start-output-log #f))

    (define-command (term-show-maximum-output)
      "Put the end of the buffer at the bottom of the window."
      (interactive)
      (goto-char (point-max))
      (recenter -1))

    (run-hooks term-load-hook)

    (define-command (term-directory directory)
      (expand-file-name (if (file-name-absolute-p directory)
                            (concat (term-file-name-prefix) directory)
                            directory)))

    (define-command (term-word word-chars)
      "Return the word of WORD-CHARS at point, or nil if none is found."
      (interactive)
      (save-excursion
        (let ((limit (point))
              (word (concat "[" word-chars "]"))
              (non-word (concat "[^" word-chars "]")))
          (when (re-search-backward non-word #f 'move)
            (forward-char 1))
          (if (or (eolp) (looking-at non-word))
              #f
              (begin
                (re-search-forward (concat word "+") limit)
                (buffer-substring (match-beginning 0) (match-end 0)))))))

    (define-command (term-match-partial-filename)
      "Return the filename at point, or nil if none is found."
      (interactive)
      (let ((filename (term-word "~/A-Za-z0-9+@:_.$#,={}-")))
        (and filename (substitute-in-file-name filename))))

    (define-command (term-dynamic-complete)
      "Dynamically perform completion at point."
      (interactive)
      (run-hook-with-args-until-success (term-dynamic-complete-functions)))

    (define-command (term-dynamic-complete-filename)
      "Dynamically complete the filename at point."
      (interactive)
      (when (term-match-partial-filename)
        (or (eq? (selected-window) (minibuffer-window))
            (message "Completing file name..."))
        (term-dynamic-complete-as-filename)))

    (define (term-dynamic-complete-as-filename)
      "Dynamically complete at point as a filename."
      (let* ((completion-ignore-case #f)
             (completion-ignored-extensions (term-completion-fignore))
             (success #t)
             (dirsuffix (cond ((not (term-completion-addsuffix)) "")
                              ((not (pair? (term-completion-addsuffix))) "/")
                              (else (car (term-completion-addsuffix)))))
             (filesuffix (cond ((not (term-completion-addsuffix)) "")
                               ((not (pair? (term-completion-addsuffix))) " ")
                               (else (cdr (term-completion-addsuffix)))))
             (filename (or (term-match-partial-filename) ""))
             (pathdir (file-name-directory filename))
             (pathnondir (file-name-nondirectory filename))
             (directory (if pathdir (term-directory pathdir) (default-directory)))
             (completion (file-name-completion pathnondir directory))
             (mini-flag (eq? (selected-window) (minibuffer-window))))
        (cond ((not completion)
               (message "No completions of %s" filename)
               (set! success #f))
              ((eq? completion #t)
               (when (term-completion-addsuffix) (insert " "))
               (or mini-flag (message "Sole completion")))
              ((string-equal completion "")
               (term-dynamic-list-filename-completions))
              (else
               (let ((file (concat (file-name-as-directory directory)
                                   completion)))
                 (insert (substring (directory-file-name completion)
                                    (%length pathnondir)))
                 (cond ((symbol? (file-name-completion completion directory))
                        (insert (if (file-directory-p file) dirsuffix filesuffix))
                        (or mini-flag (message "Completed")))
                       ((and (term-completion-recexact)
                             (term-completion-addsuffix)
                             (string-equal pathnondir completion)
                             (file-exists-p file))
                        (insert (if (file-directory-p file) dirsuffix filesuffix))
                        (or mini-flag (message "Completed shortest")))
                       ((or (term-completion-autolist)
                            (string-equal pathnondir completion))
                        (term-dynamic-list-filename-completions))
                       (else
                        (or mini-flag (message "Partially completed")))))))
        success))

    (define-command (term-replace-by-expanded-filename)
      "Dynamically expand and complete the filename at point."
      (interactive)
      (replace-match (expand-file-name (term-match-partial-filename)) #t #t)
      (term-dynamic-complete-filename))

    (define-command (term-dynamic-list-filename-completions)
      "List in help buffer possible completions of the filename at point."
      (interactive)
      (let* ((completion-ignore-case #f)
             (filename (or (term-match-partial-filename) ""))
             (pathdir (file-name-directory filename))
             (pathnondir (file-name-nondirectory filename))
             (directory (if pathdir (term-directory pathdir) (default-directory)))
             (completions (file-name-all-completions pathnondir directory)))
        (if completions
            (term-dynamic-list-completions completions)
            (message "No completions of %s" filename))))

    (define (term-dynamic-list-completions completions)
      "List in help buffer sorted COMPLETIONS."
      (let ((conf (current-window-configuration)))
        (with-output-to-temp-buffer "*Completions*"
          (display-completion-list (sort completions string-lessp) #f))
        (message "Hit space to flush")
        (let ((key #f) (first #f))
          (if (with-current-buffer "*Completions*"
                (set! key (read-key-sequence #f))
                (set! first (aref key 0))
                (and (pair? first)
                     (eq? (window-buffer (posn-window (event-start first)))
                          (get-buffer "*Completions*"))
                     (memq (key-binding key)
                           '(choose-completion))))
              (begin
                (choose-completion first)
                (set-window-configuration conf))
              (if (eqv? first 32)
                  (set-window-configuration conf)
                  (*unread-command-events*
                   (nconc (listify-key-sequence key)
                          (*unread-command-events*))))))))

    (define-command (term-ansi-make-term name program . rest)
      "Make a term process NAME in a buffer, running PROGRAM."
      (interactive)
      (let* ((startfile (and (pair? rest) (car rest)))
             (switches (if (pair? rest) (cdr rest) '()))
             (buffer (get-buffer-create name)))
        (cond ((not (term-check-proc buffer))
               (with-current-buffer buffer (term-mode))
               (term-exec buffer name program startfile switches)))
        buffer))

    (define-command (ansi-term program . args)
      "Start a terminal-emulator in a new buffer."
      (interactive (list (read-from-minibuffer
                          "Run program: "
                          (or explicit-shell-file-name
                              (getenv "ESHELL")
                              shell-file-name))))
      (let ((new-buffer-name (and (pair? args) (car args))))
        (set!term-ansi-buffer-name
             (if new-buffer-name
                 new-buffer-name
                 (if (term-ansi-buffer-base-name)
                     (if (eq? (term-ansi-buffer-base-name) #t)
                         (file-name-nondirectory program)
                         (term-ansi-buffer-base-name))
                     "ansi-term")))
        (set!term-ansi-buffer-name
             (concat "*" (term-ansi-buffer-name) "*"))
        (set!term-ansi-buffer-name
             (generate-new-buffer-name (term-ansi-buffer-name)))
        (let ((prog (split-string-shell-command program)))
          (set!term-ansi-buffer-name
               (apply term-ansi-make-term (term-ansi-buffer-name)
                      (car prog) #f (cdr prog))))
        (set-buffer (term-ansi-buffer-name))
        (term-mode)
        (term-char-mode)
        (let ((term-escape-char #f))
          (term-set-escape-char (integer->char 24)))
        (switch-to-buffer (term-ansi-buffer-name))))

    ;; Serial terminals: no serial backend exists in this tree's
    ;; process layer, so the two primitives are seams and
    ;; `serial-supported-or-barf` signals as Emacs's does where the
    ;; backend is absent.
    (define *make-serial-process-function*
      (make-parameter
       (lambda args (error "Serial processes are not supported on this system"))))
    (define *serial-process-configure-function*
      (make-parameter
       (lambda args (error "Serial processes are not supported on this system"))))

    (define (serial-port-is-file-p)
      "Guess whether serial ports are files on this system."
      (not (memq system-type '(windows-nt cygwin ms-dos))))

    (define serial-name-history
      (if (serial-port-is-file-p)
          (or (when (file-exists-p "/dev/ttys0") (list "/dev/ttys0"))
              (when (file-exists-p "/dev/ttyS0") (list "/dev/ttyS0")))
          (list "COM1")))

    (define serial-speed-history
      (list "9600" "1200" "2400" "4800" "9600" "14400" "19200"
            "28800" "38400" "57600" "115200"))

    (define (serial-nice-speed-history)
      "Return `serial-speed-history' cleaned up for a mouse-menu."
      (let ((x (sort (copy-sequence serial-speed-history)
                     (lambda (a b)
                       (when (and (string? a) (string? b))
                         (> (string-to-number a) (string-to-number b))))))
            (y '()))
        (dolist (i x)
          (when (not (equal? i (car y)))
            (set! y (cons i y))))
        y))

    (define serial-no-speed "nil")

    (define (serial-supported-or-barf)
      "Signal an error if serial processes are not supported."
      #f)

    (define (serial-read-name)
      "Read a serial port name from the user."
      (serial-supported-or-barf)
      (let* ((file-name-history serial-name-history)
             (h (car file-name-history))
             (x (if (serial-port-is-file-p)
                    (read-file-name
                     (format-prompt "Serial port" h)
                     (or (and h (file-name-directory h))
                         (and (file-exists-p "/dev/") "/dev/")
                         (and (file-exists-p "/") "/"))
                     "")
                    (read-from-minibuffer
                     (format-prompt "Serial port" h)
                     #f #f #f (cons 'file-name-history 1) #f #f))))
        (if (or (not x) (and (string? x) (= (%length x) 0)))
            (set! x h)
            (set! serial-name-history file-name-history))
        (when (or (not x) (and (string? x) (= (%length x) 0)))
          (error "No serial port selected"))
        (when (not (or (serial-port-is-file-p)
                       (string-search "\\" x)))
          (set! x (concat "\\\\.\\" x)))
        x))

    (define (serial-read-speed)
      "Read a serial port speed (in bits per second) from the user."
      (serial-supported-or-barf)
      (let* ((history serial-speed-history)
             (h (car history))
             (x (read-from-minibuffer
                 (cond ((string=? h serial-no-speed)
                        "Speed (default nil = set by port): ")
                       (h (format-prompt "Speed" (format "%s b/s" h)))
                       (else "Speed (b/s): "))
                 #f #f #f (cons 'history 1) #f #f)))
        (when (or (not x) (and (string? x) (= (%length x) 0)))
          (set! x h))
        (when (or (not x) (not (string? x)) (= (%length x) 0))
          (error "Invalid speed"))
        (if (string=? x serial-no-speed)
            (set! x #f)
            (begin
              (set! x (string-to-number x))
              (when (or (not x) (not (integer? x)) (<= x 0))
                (error "Invalid speed"))))
        (set! serial-speed-history history)
        x))

    (define-command (serial-term port speed . args)
      "Start a terminal-emulator for a serial port in a new buffer."
      (interactive (list (serial-read-name) (serial-read-speed)
                         (current-prefix-arg)))
      (serial-supported-or-barf)
      (let* ((line-mode (and (pair? args) (car args)))
             (process ((*make-serial-process-function*)
                       ':port port ':speed speed ':coding 'no-conversion
                       ':noquery #t))
             (buffer (process-buffer process)))
        (with-current-buffer buffer
          (term-mode)
          (unless line-mode
            (term-char-mode))
          (goto-char (point-max))
          (set-marker (process-mark process) (point))
          (set-process-filter process term-emulate-terminal)
          (set-process-sentinel process term-sentinel))
        (switch-to-buffer buffer)
        buffer))

    (define serial-mode-line-speed-menu #f)
    (define serial-mode-line-config-menu #f)

    (define (serial-speed)
      "Return the speed of the serial port of the current buffer's process."
      (process-contact (get-buffer-process (current-buffer)) ':speed))

    (define-command (serial-mode-line-speed-menu-1 event)
      (interactive "e")
      (save-selected-window
        (select-window (posn-window (event-start event)))
        (serial-update-speed-menu)
        (let* ((selection (serial-mode-line-speed-menu event))
               (binding (and selection (lookup-key serial-mode-line-speed-menu
                                                   (vector (car selection))))))
          (when binding (call-interactively binding)))))

    (define (serial-mode-line-speed-menu event)
      (x-popup-menu event serial-mode-line-speed-menu))

    (define (serial-update-speed-menu)
      (set! serial-mode-line-speed-menu (make-sparse-keymap "Speed (b/s)"))
      (define-key serial-mode-line-speed-menu
        (vector 'serial-mode-line-speed-menu-other)
        (list 'menu-item "Other..."
              (lambda (_event)
                (let ((speed (serial-read-speed)))
                  ((*serial-process-configure-function*) ':speed speed)
                  (term-update-mode-line)
                  (message "Speed set to %d b/s" speed)))))
      (dolist (str (serial-nice-speed-history))
        (let ((num (or (and (string? str) (string-to-number str)) 0)))
          (define-key
           serial-mode-line-speed-menu
           (vector (make-symbol (format "serial-mode-line-speed-menu-%s" str)))
           (list 'menu-item str
                 (lambda (_event)
                   ((*serial-process-configure-function*) ':speed num)
                   (term-update-mode-line)
                   (message "Speed set to %d b/s" num))
                 ':button (list ':toggle (= (serial-speed) num)))))))

    (define-command (serial-mode-line-config-menu-1 event)
      (interactive "e")
      (save-selected-window
        (select-window (posn-window (event-start event)))
        (serial-update-config-menu)
        (let* ((selection (serial-mode-line-config-menu event))
               (binding (and selection (lookup-key serial-mode-line-config-menu
                                                   (vector (car selection))))))
          (when binding (call-interactively binding)))))

    (define (serial-mode-line-config-menu event)
      (x-popup-menu event serial-mode-line-config-menu))

    (define (serial-update-config-menu)
      (set! serial-mode-line-config-menu (make-sparse-keymap "Configuration"))
      (let ((config (process-contact
                     (get-buffer-process (current-buffer)) #t)))
        (dolist (y '((:flowcontrol hw   "Hardware flowcontrol (RTS/CTS)")
                     (:flowcontrol sw   "Software flowcontrol (XON/XOFF)")
                     (:flowcontrol nil  "No flowcontrol")
                     (:stopbits    2    "2 stopbits")
                     (:stopbits    1    "1 stopbit")
                     (:parity      odd  "Odd parity")
                     (:parity      even "Even parity")
                     (:parity      nil  "No parity")
                     (:bytesize    7    "7 bits per byte")
                     (:bytesize    8    "8 bits per byte")))
          (define-key serial-mode-line-config-menu
            (vector (make-symbol (format "%s-%s" (nth 0 y) (nth 1 y))))
            (list 'menu-item (nth 2 y)
                  (lambda (_event)
                    ((*serial-process-configure-function*)
                     (nth 0 y) (nth 1 y))
                    (term-update-mode-line)
                    (message "%s" (nth 2 y)))
                  ':button (list ':toggle
                                 (equal? (plist-get config (nth 0 y))
                                         (nth 1 y))))))))


    ))
