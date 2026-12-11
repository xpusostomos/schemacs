(define-library (schemacs external magit magit-process)
  ;; GNU Magit's `lisp/magit-process.el' (Magit 4.7.2), tranche 1: the
  ;; options, the process section class and mode, the process buffer,
  ;; the synchronous runners and the internals they stand on.
  ;;
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **The synchronous entry points other magit libraries already call
  ;; live in magit-git.scm** (a placement departure taken while this
  ;; library was unported): `magit-git', `magit-run-git',
  ;; `magit-set-all''s `magit-call-git' seam, `magit-process-git',
  ;; `magit-process-file', `magit-process-environment' and
  ;; `magit--process-coding-system'. This library defines the *real*
  ;; bodies under those names and installs them on the seam parameters
  ;; magit-git.scm declares; magit-git cannot import it back (a cycle),
  ;; so the wrappers there stay and delegate.
  ;;
  ;; **`with-editor` is installed, not a gap.** The package is ported
  ;; (`(schemacs external with-editor with-editor)`), so
  ;; `*with-editor*-function*` and
  ;; `*with-editor-set-process-filter-function*` default to its runtime
  ;; and its filter setter, and `*with-editor-emacsclient-executable*`
  ;; is re-exported from it - one variable, as in Emacs. The parameters
  ;; stay so a test can stand in for the editor.
  ;;
  ;; A `defcustom` is a parameter named `*...*`, read/set by calling it
  ;; (AGENTS.md).
  ;;------------------------------------------------------------

  (import
    (scheme base)
    (only (guile) set-car! caddr cdddr cadddr)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$)
            (cond-let--thread$ thread$)
            (cond-let--when$ when$)
            (cond-let--and-let* and-let*)
            (cond-let--and-let and-let)
            (cond-let--if-let* if-let*)
            (cond-let--if-let if-let)
            (cond-let--when-let* when-let*)
            (cond-let--when-let when-let)
            (cond-let--while-let* while-let*)
            (cond-let--while-let while-let))
    (only (schemacs external cond-let cond-let) cond-let)
    (schemacs external llama llama)
    (only (schemacs external with-editor with-editor)
          %with-editor-runtime with-editor-set-process-filter
          *with-editor-emacsclient-executable*)
    (only (schemacs external magit magit-base)
          *magit-start-process-function*
          magit--ellipsis magit-confirm magit-msg)
    (only (schemacs external magit magit-git)
          magit-git-executable magit-git-environment
          magit-git-output-coding-system magit-process-git-arguments
          magit-rev-parse magit-run-hooks-from-githooks
          magit--record-separated-gitdir
          magit-process-git-arguments--split magit-githook-directory
          magit--early-process-lines magit--with-safe-default-directory
          magit-toplevel magit--toplevel-safe
          magit-process-file magit--process-coding-system
          magit--refresh-cache *magit--refresh-cache*
          magit-with-editor magit-with-editor-envvar
          *magit-process-raise-error*
          magit-toggle-subprocess-record
          *magit-process-git-function* *magit-call-git-function*
          *magit-process-buffer-function* *magit-process-insert-section-function*
          *magit-process-finish-section-function*
          *magit-process-environment-function*)

    (only (schemacs external magit magit-mode)
          magit-mode magit-mode-map magit-refresh
          magit-get-mode-buffer magit-mode-get-buffers
          magit-display-buffer magit-generate-new-buffer
          magit-hack-dir-local-variables
          magit-repository-local-set magit-repository-local-get
          magit-repository-local-repository
          magit-maybe-save-repository-buffers
          *magit-inhibit-refresh* magit-refresh-buffer-hook)
    (only (schemacs external magit magit-section)
          magit-section <magit-section> magit-root-section magit--section-type-alist
          magit-insert-section magit-insert-heading magit-section-hide
          magit-section-update-highlight
          magit-insert-section--current magit-insert-section--parent
          magit-insert-section--oldroot
          magit-get-section magit--propertize-face
          magit-section-show magit-section-pre-command-section
          magit-section-value-if)
    (only (schemacs ansi-color) ansi-color-apply ansi-color-apply-on-region)
    (only (schemacs cmds) backward-char delete-char forward-char)
    (only (schemacs callproc) call-process-region shell-file-name)
    (only (schemacs custom) defgroup define-custom)
    (only (schemacs core derived) define-derived-mode)
    (only (schemacs faces) defface)
    (only (schemacs core eieio) defclass oref oset)
    (only (schemacs process)
          processp process-name process-buffer process-mark set-process-mark
          process-sentinel process-filter process-status process-exit-status
          process-put process-get process-live-p process-command
          interrupt-process kill-process process-send-string
          process-send-region process-send-eof
          start-file-process make-process start-process
          list-system-processes
          process-attributes
          set-process-sentinel set-process-filter set-process-buffer
          process-query-on-exit-flag *process-environment*
          *process-connection-type*
          *default-process-coding-system*)
    (only (schemacs marker)
          copy-marker marker-position set-marker set-marker-insertion-type
          markerp)
    (only (schemacs buffer)
          current-buffer buffer-live-p with-current-buffer get-buffer-create
          bufferp set-buffer-modified-p
          *inhibit-read-only* set-buffer-local-value! buffer-local-value
          get-buffer buffer-list major-mode call-with-buffer-local
          default-directory generate-new-buffer set!buffer-default-directory)
    (only (schemacs editfns)
          point point-min point-max goto-char insert delete-region
          forward-line pos-eol pos-bol buffer-string buffer-substring-no-properties
          format message propertize
          *inhibit-message* save-excursion user-login-name
          insert-before-markers-and-inherit)
    (only (schemacs search)
          string-match re-search-backward re-search-forward match-string
          match-string-no-properties replace-match save-match-data)
    (only (schemacs data) string-to-number number-to-string)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs minibuffer) yes-or-no-p minibufferp read-from-minibuffer
          read-char-choice)
    (only (schemacs core cl-seq) cl-position)
    (only (schemacs env) getenv setenv)
    (only (schemacs auth-source) read-passwd auth-source-search)
    (only (schemacs casefiddle) downcase capitalize)
    (only (schemacs keyboard) abort-recursive-edit where-is-internal)
    (only (schemacs keymap) keymap define-key set-keymap-parent key-description)
    (only (schemacs window)
          switch-to-buffer-other-window pop-to-buffer)
    (only (schemacs frame) *max-mini-window-height*
          window-list window-buffer selected-window *pre-command-hook*)
    (only (schemacs fns)
          concat plist-get plist-put mapconcat %length
          %substring substring-no-properties)
    (only (schemacs files)
          file-relative-name
          expand-file-name insert-file-contents)
    (only (schemacs fileio) directory-file-name file-name-nondirectory
          file-name-directory file-name-as-directory path-separator)
    (only (schemacs dired) dired-uncache)
    (only (schemacs xdisp) file-remote-p force-mode-line-update)
    (only (schemacs textprop) get-text-property
          remove-list-of-text-properties)
    (only (schemacs subr)
          with-temp-buffer
          user-error ignore-errors flatten-tree
          run-hooks run-hook-with-args run-hook-with-args-until-success
          add-hook remove-hook assq-delete-all
          string-suffix-p kbd shell-quote-argument split-string)
    (only (schemacs timefns) format-time-string)
    (only (schemacs core timer) run-with-timer)
    (only (schemacs eval) funcall run-hook-wrapped)
    (only (schemacs core subr-x) string-join)
    (only (schemacs core seq) seq-find seq-some))

  (export
    ;; Options and faces
    *magit-process-connection-type* *magit-need-cygwin-noglob*
    *magit-process-popup-time* *magit-process-log-max*
    *magit-process-error-tooltip-max-lines*
    *magit-credential-cache-daemon-socket*
    *magit-process-yes-or-no-prompt-regexp*
    *magit-process-password-prompt-regexps*
    *magit-process-find-password-functions*
    *magit-process-username-prompt-regexps* *magit-process-prompt-functions*
    *magit-process-ensure-unix-line-ending*
    *magit-process-display-mode-line-error* *magit-show-process-buffer-hint*
    *magit-process-apply-ansi-colors* *magit-process-timestamp-format*
    magit-process-ok magit-process-ng magit-mode-line-process
    magit-mode-line-process-error
    ;; Mode and buffer
    magit-process-mode-map magit-process-mode magit-process-buffer
    magit-process-kill magit-process-section
    ;; Synchronous runners (the real bodies; magit-git.scm delegates)
    magit-call-git magit-call-process magit-process-git
    magit-process-environment magit-run-git magit-git
    magit-run-git-with-input magit-this-process
    magit-run-git-async magit-run-git-with-editor magit-run-git-sequencer
    magit-start-git magit-start-process magit-parse-git-async
    magit-sequencer-process-sentinel
    *magit-pre-call-git-hook* *magit-post-call-git-functions*
    *magit-process-raise-error* *magit-pre-start-git-hook*
    ;; Internals
    magit-process-setup magit-process-insert-section
    magit-process-format-arguments magit-process-truncate-log
    magit-process-finish magit-process-finish-section
    magit-process-sentinel magit-process-filter
    magit-process-display-buffer magit-process-error-summary
    magit-process-error-tooltip magit--log-action
    magit-process-set-mode-line magit-process-set-mode-line-error-status
    magit-process-unset-mode-line-error-status magit-process-unset-mode-line
    magit-process-remove-bogus-errors magit-process-match-prompt
    magit-process-yes-or-no-prompt magit-process-username-prompt
    magit-process-password-prompt magit-process-password-auth-source
    magit-process-make-keymap
    *with-editor*-function* *with-editor-set-process-filter-function*
    *with-editor-emacsclient-executable*
    *magit-credential-hook* magit-maybe-start-credential-cache-daemon
    magit-process-git-credential-manager-core
    magit-this-error set!magit-this-error)

  (begin

    (defgroup magit-process ()
      "Running Git and other subprocesses.")

    (define (%pos position)
      ;; Emacs's arithmetic coerces a marker; Scheme's does not. The
      ;; magit-section slots are markers, so every arithmetic use goes
      ;; through this, as magit-section.scm's own `%pos' does.
      (if (markerp position) (marker-position position) position))

    (defclass magit-process-section (magit-section)
      ((process :initform #f)))

    (define %magit-process-functions-loaded #f)

    ;;----------------------------------------------------------------
    ;; Options - `:52'
    ;;----------------------------------------------------------------

    (define-custom *magit-process-connection-type* #t
      "Connection type used for the Git process.

If nil, use pipes: this is usually more efficient, and works on Cygwin.
If t, use ptys: this enables Magit to prompt for passphrases when needed."
      :type '(choice (const :tag "Pipe" nil) (const :tag "Pty" t))
      :group 'magit-process)
    ;; ^ Emacs's default is `(not (eq system-type 'cygwin))'; this
    ;; platform is gnu/linux, so `t`.

    (define-custom *magit-need-cygwin-noglob* #f
      "Whether to use a workaround for Cygwin's globbing behavior."
      :type '(choice (const :tag "Yes" t) (const :tag "No" nil))
      :group 'magit-process)
    ;; ^ Emacs computes this on w32 only; the standard here is nil.

    (define-custom *magit-process-popup-time* -1
      "Popup the process buffer if a command takes longer than this many seconds."
      :type '(choice (const :tag "Never" -1)
                     (const :tag "Immediately" 0)
                     (integer :tag "After this many seconds"))
      :group 'magit-process)

    (define-custom *magit-process-log-max* 32
      "Maximum number of sections to keep in a process log buffer."
      :type '(choice (const :tag "Never remove old sections" nil) integer)
      :group 'magit-process)

    (define-custom *magit-process-error-tooltip-max-lines* 20
      "The number of lines for `magit-process-error-lines' to return."
      :type '(choice (const :tag "Use summary line" nil) integer)
      :group 'magit-process)

    (define-custom *magit-credential-cache-daemon-socket*
      ;; Emacs's standard (`magit-process.el:116'): the socket named by
      ;; Git's cache credential helper, if there is one.
      (let loop ((lines (ignore-errors
                          (magit--early-process-lines
                           (magit-git-executable)
                           "config" "--get-all" "credential.helper"))))
        (cond
         ((null? lines) #f)
         (else
          (let* ((parts (split-string (car lines)))
                 (prog (car parts))
                 (args (cdr parts)))
            (if (and prog
                     (string-match
                      "\\`\\(?:\\(?:/.*/\\)?git-credential-\\)?cache\\'"
                      prog))
                (or (cadr (member "--socket" args))
                    (expand-file-name "~/.git-credential-cache/socket"))
                (loop (cdr lines)))))))
      "If non-nil, start a credential cache daemon using this socket."
      :type '(choice (file :tag "Socket")
                     (const :tag "Don't start a cache daemon" nil))
      :group 'magit-process)

    (define-custom *magit-process-yes-or-no-prompt-regexp*
      (string-append " [([]"
                     "\\([Yy]\\(?:es\\)?\\)"
                     "[/|]"
                     "\\([Nn]o?\\)"
                     "\\(?:/\\[fingerprint\\]\\)?"
                     "[])] ?[?:]? ?$")
      "Regexp matching Yes-or-No prompts of Git and its subprocesses."
      :type 'regexp
      :group 'magit-process)

    (define-custom *magit-process-password-prompt-regexps*
      '("^\\(\\(Please e\\|E\\)nter \\(the \\)?p\\|P\\)assphrase.*: ?$"
        "^\\(\\(Please e\\|E\\)nter \\(the \\)?p\\|P\\)assword: ?$"
        "^\\(\\(Please e\\|E\\)nter \\(the \\)?p\\|P\\)assword for [\"']?\\(https?://\\)?\\(?99:[^\"']+\\)[\"']?: ?$"
        "^(\\(?1:[^) ]+\\)) Password for \\(?99:\\1\\): ?$"
        "^\\(?99:[^']+\\)\\('s\\)? password: ?$"
        "^Token: ?$"
        "^Yubikey for .*: ?$"
        "^Enter PIN for .*: ?$"
        "Please enter the passphrase for the ssh key"
        "Please enter the passphrase to unlock the OpenPGP secret key")
      "List of regexps matching password prompts of Git and its subprocesses."
      :type '(repeat regexp)
      :group 'magit-process)

    (define-custom *magit-process-find-password-functions* '()
      "List of functions to try in sequence to get a password."
      :type 'hook
      :options (list 'magit-process-password-auth-source)
      :group 'magit-process)

    (define-custom *magit-process-username-prompt-regexps*
      '("^Username for '.*': ?$")
      "List of regexps matching username prompts of Git and its subprocesses."
      :type '(repeat regexp)
      :group 'magit-process)

    (define-custom *magit-process-prompt-functions* '()
      "List of functions used to forward arbitrary questions to the user."
      :type 'hook
      :group 'magit-process)

    (define-custom *magit-process-display-mode-line-error* #t
      "Whether Magit should retain and highlight process errors in the mode line."
      :type 'boolean
      :group 'magit-process)

    (define-custom *magit-show-process-buffer-hint* #t
      "Whether to append hint about process buffer to Git error messages."
      :type 'boolean
      :group 'magit-process)

    (define-custom *magit-process-apply-ansi-colors* #f
      "Whether and when to apply color escapes in the process buffer."
      :type '(choice (const :tag "Do not apply" nil)
                     (const :tag "Apply when subprocess has finished" t)
                     (const :tag "Apply using process filter" filter))
      :group 'magit-process)

    (define-custom *magit-process-timestamp-format* #f
      "Format of timestamp for each process in the process buffer."
      :type '(choice (const :tag "None" nil) string)
      :group 'magit-process)

    (define magit-tramp-pipe-stty-settings "")
    ;; ^ `defvar` in the C; a plain variable.

    (defface 'magit-process-ok
      '((#t :inherit magit-section-heading :foreground "green"))
      "Face for zero exit-status."
      ':group 'magit-faces)

    (defface 'magit-process-ng
      '((#t :inherit magit-section-heading :foreground "red"))
      "Face for non-zero exit-status."
      ':group 'magit-faces)

    (defface 'magit-mode-line-process
      '((#t :inherit mode-line-emphasis))
      "Face for `mode-line-process' status when Git is running for side-effects."
      ':group 'magit-faces)

    (defface 'magit-mode-line-process-error
      '((#t :inherit error))
      "Face for `mode-line-process' error status."
      ':group 'magit-faces)

    ;;----------------------------------------------------------------
    ;; Process Mode - `:356'
    ;;----------------------------------------------------------------

    (define *magit-process-mode-hook* (make-parameter '()))

    (define magit-process-mode-map (keymap '*magit-process-mode-map*))
    (set-keymap-parent magit-process-mode-map magit-mode-map)
    (define-key magit-process-mode-map (vector 'remap 'magit-refresh)
                'undefined)
    (define-key magit-process-mode-map (vector 'remap 'magit-delete-thing)
                'magit-process-kill)

    (define-derived-mode (magit-process-mode magit-mode "Magit Process"
                                             magit-process-mode-map
                                             *magit-process-mode-hook*)
      "Mode for looking at Git process output."
      :interactive #f
      :group 'magit-process
      (magit-hack-dir-local-variables)
      (set-buffer-local-value! (current-buffer) 'magit--imenu-item-types
                               'process))

    (define-command (magit-process-buffer . nodisplay-arg)
      "Display the current repository's process buffer.

If that buffer doesn't exist yet, then create it.
Non-interactively return the buffer and unless
optional NODISPLAY is non-nil also display it."
      (interactive)
      (let ((nodisplay (and (pair? nodisplay-arg) (car nodisplay-arg)))
            (topdir (magit-toplevel)))
        (unless topdir
          (magit--with-safe-default-directory
            #f
            (set! topdir (default-directory))
            (let ((prev #f))
              (let loop ()
                (unless (equal? topdir prev)
                  (set! prev topdir)
                  (set! topdir
                        (file-name-directory (directory-file-name topdir)))
                  (loop))))))
        (let ((buffer (or (seq-find
                           (lambda (b)
                             (with-current-buffer b
                               (and (eq? (major-mode) 'magit-process-mode)
                                    (equal? (default-directory) topdir))))
                           (buffer-list))
                          (magit-generate-new-buffer 'magit-process-mode
                                                     #f topdir))))
          (with-current-buffer buffer
            (if (magit-root-section)
                (when (*magit-process-log-max*)
                  (magit-process-truncate-log))
                (begin
                  (magit-process-mode)
                  (parameterize ((*inhibit-read-only* #t))
                    ;; Emacs `(make-local-variable
                    ;; 'text-property-default-nonsticky)' only localises
                    ;; it; the local value is the empty alist. `#t' here
                    ;; made every interval's plist `#t' and the property
                    ;; walk raised in `assq'.
                    (set-buffer-local-value!
                     (current-buffer) 'text-property-default-nonsticky '())
                    (magit-insert-section (processbuf)
                      (insert "\n"))))))
          (unless nodisplay
            (magit-display-buffer buffer))
          buffer)))

    (define-command (magit-process-kill)
      "Interrupt or kill the process at point."
      (interactive)
      (cond-let
        #(#(process (magit-section-value-if 'process)))
        ((not process)
         (message "No process at point"))
        ((not (eq? (process-status process) 'run))
         (message "Process no longer running"))
        ((not (eq? (process-get process 'sigint) #t))
         (magit-confirm 'kill-process)
         (process-put process 'sigint #t)
         (interrupt-process process))
        ;; Emacs writes this last clause body-less: `((kill-process
        ;; process))' is a cond clause whose test does the work. `else'
        ;; is Scheme auxiliary syntax and cond-let does not read it.
        ((kill-process process))))

    ;;----------------------------------------------------------------
    ;; Synchronous Processes - `:425'
    ;;----------------------------------------------------------------

    (define magit-this-process #f)
    (define *magit-pre-call-git-hook* (make-parameter
                                     (list magit-maybe-save-repository-buffers)))
    (define *magit-post-call-git-functions* (make-parameter '()))
    (define *magit-pre-start-git-hook* (make-parameter
                                      (list magit-maybe-save-repository-buffers)))

    (define (magit-git . args)
      "Call Git synchronously in a separate process, for side-effects."
      (parameterize ((*magit-process-raise-error* #t))
        (magit-call-git args)))

    (define (magit-run-git . args)
      "Call Git synchronously in a separate process, and refresh."
      (parameterize ((*magit--refresh-cache* (list (cons 0 0))))
        (let ((status (magit-call-git args)))
          (when (member (car args) '("init" "clone"))
            (*magit--refresh-cache* #f))
          (magit-refresh)
          status)))

    (define (magit-call-git . args)
      "Call Git synchronously in a separate process."
      (run-hooks *magit-pre-call-git-hook*)
      (let* ((args (flatten-tree args))
             (status (parameterize ((*default-process-coding-system*
                                     (magit--process-coding-system)))
                       (apply magit-call-process
                              (magit-git-executable)
                              (magit-process-git-arguments args)))))
        (ignore-errors
          (run-hook-with-args *magit-post-call-git-functions* status args))
        status))

    (define (magit-call-process program . args)
      "Call PROGRAM synchronously in a separate process."
      (let* ((setup (magit-process-setup program args))
             (process-buf (car setup))
             (section (cdr setup)))
        (magit-process-finish
         (parameterize ((*inhibit-read-only* #t))
           (apply magit-process-file program #f process-buf #f args))
         process-buf (current-buffer) (default-directory) section)))
    ;; ^ **The C's `pcase-let*` binds the setup answer once.** Calling it
    ;; twice (as a first draft here did) inserts two sections; the
    ;; binding must be one call, which is what the `let*` does.

    (define (magit-process-git destination . args)
      "Call Git synchronously in a separate process, returning its exit code."
      (apply magit-process-file
             (magit-git-executable)
             #f destination #f
             (magit-process-git-arguments args)))

    (define (magit-process-environment)
      "Prepend `magit-git-environment' to `process-environment'."
      (cond
       ((file-remote-p (default-directory))
        (append magit-git-environment (*process-environment*)))
       (else
        (append magit-git-environment
                (let ((hookdir magit-githook-directory))
                  (if hookdir
                      (list (concat "PATH=" hookdir path-separator
                                    (or (getenv "PATH") "")))
                      '()))
                (*process-environment*)))))
    ;; ^ The w32 `magit--git-w32-path-hack' and Cygwin noglob arms are
    ;; dead on gnu/linux and are named in the library header. The
    ;; githook PATH entry is carried.

    (define (magit-run-git-with-input . args)
      "Call Git in a separate process, with the current buffer as input."
      (parameterize ((*process-environment* (magit-process-environment))
                     (*default-process-coding-system*
                      (magit--process-coding-system)))
        (run-hooks *magit-pre-call-git-hook*)
        (let* ((flat-args (magit-process-git-arguments args #t))
               (setup (magit-process-setup (magit-git-executable) flat-args))
               (process-buf (car setup))
               (section (cdr setup)))
          (magit-process-finish
           (parameterize ((*inhibit-read-only* #t))
             (apply call-process-region (point-min) (point-max)
                    (magit-git-executable) #f process-buf #f flat-args))
           process-buf #f (default-directory) section))))

    ;;----------------------------------------------------------------
    ;; Asynchronous Processes - `:626'
    ;;----------------------------------------------------------------

    (define (magit-run-git-async . args)
      "Start Git, prepare for refresh, and return the process object."
      (magit-msg "Running %s %s" (magit-git-executable)
                 (let ((m (string-join (flatten-tree args) " ")))
                   (remove-list-of-text-properties 0 (%length m) '(face) m)
                   m))
      (if (or (not (magit-run-hooks-from-githooks))
              (not (*with-editor-emacsclient-executable*))
              (file-remote-p (default-directory)))
          (magit-start-git #f args)
          ;; Emacs's `with-editor*': with-editor is the approved seam,
          ;; so the branch is only taken when a caller installed it.
          (if (*with-editor*-function*)
              ((*with-editor*-function*)
               "MAGIT_HOOK_EDITOR"
               (lambda () (magit-start-git #f args)))
              (magit-start-git #f args))))

    (define (magit-run-git-with-editor . args)
      "Export GIT_EDITOR and start Git."
      (magit-msg "Running %s %s" (magit-git-executable)
                 (let ((m (string-join (flatten-tree args) " ")))
                   (remove-list-of-text-properties 0 (%length m) '(face) m)
                   m))
      (magit--record-separated-gitdir)
      (magit-with-editor
       (if (or (not (magit-run-hooks-from-githooks))
               (not (*with-editor-emacsclient-executable*))
               (file-remote-p (default-directory)))
           (magit-start-git #f args)
           (begin
             (setenv "MAGIT_HOOK_EDITOR" (getenv magit-with-editor-envvar))
             (magit-start-git #f args)))))

    (define (magit-run-git-sequencer . args)
      "Export GIT_EDITOR and start a sequencer Git command."
      (apply magit-run-git-with-editor args)
      (set-process-sentinel magit-this-process
                            magit-sequencer-process-sentinel)
      magit-this-process)

    (define (magit-start-git input . args)
      "Start Git, prepare for refresh, and return the process object."
      (run-hooks *magit-pre-start-git-hook*)
      (parameterize ((*default-process-coding-system*
                      (magit--process-coding-system)))
        (apply magit-start-process (magit-git-executable) input
               (magit-process-git-arguments args #t))))

    (define (magit-start-process program . rest)
      "Start PROGRAM, prepare for refresh, and return the process object."
      ;; Emacs: (PROGRAM &optional INPUT &rest ARGS).
      (let* ((input (and (pair? rest) (car rest)))
             (args (if (and (pair? rest) (pair? (cdr rest)))
                       (cdr rest)
                       '()))
             (setup (magit-process-setup program args))
             (process-buf (car setup))
             (section (cdr setup))
             (process
              ;; `process-connection-type' (`t' = pty, nil = pipe): with
              ;; no input do not use a pty, because it would set icrnl
              ;; and modify the input (#20). The Tramp arms are not
              ;; carried - there is no Tramp here.
              (parameterize ((*process-connection-type*
                              (and (not input)
                                   (*magit-process-connection-type*)))
                            (*process-environment* (magit-process-environment))
                            (*default-process-coding-system*
                             (magit--process-coding-system)))
                (apply start-file-process
                       (file-name-nondirectory program)
                       process-buf program args))))
        (if (*with-editor-set-process-filter-function*)
            ((*with-editor-set-process-filter-function*)
             process magit-process-filter)
            (set-process-filter process magit-process-filter))
        (set-process-sentinel process magit-process-sentinel)
        (set-process-buffer process process-buf)
        (process-put process 'section section)
        (process-put process 'command-buf (current-buffer))
        (process-put process 'default-dir (default-directory))
        (when (*magit-inhibit-refresh*)
          (process-put process 'inhibit-refresh #t))
        (oset section process process)
        (with-current-buffer process-buf
          (set-marker (process-mark process) (point)))
        (when input
          (with-current-buffer input
            (process-send-region process (point-min) (point-max))
            (process-send-eof process)))
        (set! magit-this-process process)
        (oset section value process)
        (magit-process-display-buffer process)
        process))

    (define (magit-parse-git-async . args)
      ;; GNU Emacs's `magit-parse-git-async' (`magit-process.el:787').
      ;; **Named departure**: Emacs passes `:stderr stderr-buf', and
      ;; this tree's `make-process' does not carry `:stderr' (its own
      ;; header's departure) - standard error is mixed into the output
      ;; buffer. The variable is still put on the process for the
      ;; callers that read it.
      (set! args (magit-process-git-arguments args #t))
      (let ((command-buf (current-buffer))
            (stdout-buf (generate-new-buffer " *git-stdout*"))
            (stderr-buf (generate-new-buffer " *git-stderr*"))
            (toplevel (magit-toplevel)))
        (with-current-buffer stdout-buf
          (set!buffer-default-directory (current-buffer) toplevel)
          (let ((process
                 (parameterize ((*process-environment*
                                 (magit-process-environment)))
                   (apply make-process
                          ':name "git"
                          ':buffer stdout-buf
                          ;; `:stderr' stderr-buf is not carried.
                          ':command (cons (magit-git-executable) args)
                          ':coding (magit--process-coding-system)
                          ':file-handler #t
                          '()))))
            (process-put process 'command-buf command-buf)
            (process-put process 'stderr-buf stderr-buf)
            (process-put process 'parsed (point))
            (set! magit-this-process process)
            process))))

    ;;----------------------------------------------------------------
    ;; Process Internals - `:813'
    ;;----------------------------------------------------------------

    (set! magit--section-type-alist
          (cons (cons 'process 'magit-process-section)
                (assq-delete-all 'process magit--section-type-alist)))

    (define *with-editor*-function*
      (make-parameter
       (lambda (envvar thunk) (%with-editor-runtime envvar thunk))))
    (define *with-editor-set-process-filter-function*
      (make-parameter with-editor-set-process-filter))
    ;; ^ with-editor's runtime and filter setter. Emacs writes
    ;; `(with-editor* ...)` and `(with-editor-set-process-filter ...)`
    ;; directly; a library's macro cannot be a value here, so the
    ;; runtime half is what the parameter is seeded with, and the
    ;; parameters stay for a test that stands in for the editor.
    ;;
    ;; `*with-editor-emacsclient-executable*' is imported and
    ;; re-exported above: it is with-editor's own option
    ;; (`with-editor.el`), one variable as in Emacs, not a second copy.
    (define (with-editor*-available?)
      (and (*with-editor*-function*)
           (*with-editor-set-process-filter-function*)))

    (define (magit-process-setup program args)
      (magit-process-set-mode-line program args)
      (let ((pwd (default-directory))
            (buf (magit-process-buffer #t)))
        (cons buf
              (with-current-buffer buf
                (let ((section (magit-process-insert-section
                                pwd program args #f #f #f)))
                  (backward-char 1)
                  section)))))

    (define (magit-process-insert-section pwd program args . rest)
      (let ((errcode (and (pair? rest) (car rest)))
            (errlog (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (face (and (pair? rest) (pair? (cdr rest)) (pair? (cddr rest))
                       (caddr rest))))
        (parameterize ((*inhibit-read-only* #t))
          ;; Emacs also binds the section machinery to the root: a
          ;; process started during another section's insertion is a
          ;; child of the root, not of that section.
          (call-with-buffer-local 'magit-insert-section--current #f
            (lambda ()
              (call-with-buffer-local 'magit-insert-section--parent
                                      (magit-root-section)
                (lambda ()
                  (call-with-buffer-local 'magit-insert-section--oldroot #f
                    (lambda ()
                      (goto-char (- (point-max) 1))
                      (let ((section
                             (magit-insert-section (process)
                               (insert (if errcode
                                           (format "%3s " (propertize
                                                           (number-to-string errcode)
                                                           'font-lock-face 'magit-process-ng))
                                           "run "))
                               (when (*magit-process-timestamp-format*)
                                 (insert (format-time-string
                                          (*magit-process-timestamp-format*)) " "))
                               (let ((cmd (concat
                                           (let ((a (file-name-as-directory
                                                     (expand-file-name pwd)))
                                                 (b (file-name-as-directory
                                                     (expand-file-name
                                                      (default-directory)))))
                                             (if (equal? a b)
                                                 ""
                                                 (concat (file-relative-name
                                                          pwd (default-directory)) " ")))
                                           (magit-process-format-arguments program args))))
                                 (magit-insert-heading
                                  (if face (magit--propertize-face cmd face) cmd)))
                               (when errlog
                                 (if (bufferp errlog)
                                     (insert (with-current-buffer errlog
                                               (buffer-substring-no-properties
                                                (point-min) (point-max))))
                                     (begin
                                       (insert-file-contents errlog)
                                       (goto-char (- (point-max) 1)))))
                               (insert "\n"))))
                        section))))))))))

    (define (magit-process-format-arguments program args)
      (cond
       ((and args (equal? program (magit-git-executable)))
        (let* ((split (magit-process-git-arguments--split program args))
               (global (car split))
               (local (cadr split)))
          (concat
           (propertize (file-name-nondirectory program)
                       'font-lock-face 'magit-section-heading)
           " "
           (propertize (magit--ellipsis)
                       'font-lock-face 'magit-section-heading
                       'help-echo (string-join global " "))
           " "
           (propertize (mapconcat shell-quote-argument local " ")
                       'font-lock-face 'magit-section-heading))))
       ((and args (equal? program shell-file-name))
        (propertize (car (cdr args)) 'font-lock-face 'magit-section-heading))
       (else
        (concat (propertize (file-name-nondirectory program)
                            'font-lock-face 'magit-section-heading)
                " "
                (propertize (mapconcat shell-quote-argument args " ")
                            'font-lock-face 'magit-section-heading)))))

    (define (magit-process-truncate-log)
      (let* ((head '())
             (tail (oref (magit-root-section) children))
             (count (length tail)))
        (when (> (+ 1 count) (*magit-process-log-max*))
          (let loop ()
            (when (and (pair? (cdr tail))
                       (> count (quotient (*magit-process-log-max*) 2)))
              (let ((section (car tail)))
                (let ((process (oref section process)))
                  (cond ((not process) #f)
                        ((memq (process-status process) '(exit signal))
                         (parameterize ((*inhibit-read-only* #t))
                           (delete-region (%pos (oref section start))
                                          (+ 1 (%pos (oref section end)))))
                         (set! count (- count 1)))
                        (else (set! head (cons section head)))))
                (set! tail (cdr tail))
                (loop))))
          (oset (magit-root-section) children
                (append (reverse head) tail)))))

    (define (magit-process-sentinel process event)
      "Default sentinel used by `magit-start-process'."
      (when (memq (process-status process) '(exit signal))
        (set! event (%substring event 0 -1))
        (when (string-match "^finished" event)
          (message (concat (capitalize (process-name process)) " finished")))
        (magit-process-finish process)
        (when (eq? process magit-this-process)
          (set! magit-this-process #f))
        (unless (process-get process 'inhibit-refresh)
          (let ((command-buf (process-get process 'command-buf)))
            (if (buffer-live-p command-buf)
                (with-current-buffer command-buf
                  (magit-refresh))
                (with-temp-buffer
                  (set!buffer-default-directory
                   (current-buffer) (process-get process 'default-dir))
                  (magit-refresh)))))))

    (define (magit-sequencer-process-sentinel process event)
      "Special sentinel used by `magit-run-git-sequencer'."
      (when (memq (process-status process) '(exit signal))
        (magit-process-sentinel process event)
        (let ((process-buf (process-buffer process)))
          (when (buffer-live-p process-buf)
            (let ((status-buf (with-current-buffer process-buf
                                (magit-get-mode-buffer
                                 'magit-status-mode))))
              (when status-buf
                (with-current-buffer status-buf
                  (let* ((cmd+args (process-command process))
                         (split (magit-process-git-arguments--split
                                 (car cmd+args) (cdr cmd+args)))
                         (local (cadr split))
                         ;; Emacs `pcase's these strings against the
                         ;; *local arguments list*; a no-match is
                         ;; Emacs's "no clause" error, and is #f here.
                         (kind (cond ((member local '("rebase" "am"))
                                      'rebase-sequence)
                                     ((member local '("cherry-pick" "revert"))
                                      'sequence)
                                     (else #f)))
                         (section
                          (and kind
                               (magit-get-section
                                (list (cons 'commit
                                            (magit-rev-parse "HEAD"))
                                      (cons kind #f)
                                      '(status))))))
                    (when section
                      (goto-char (oref section start))
                      (magit-section-update-highlight))))))))))

    (define (magit-process-filter proc string)
      "Default filter used by `magit-start-process'."
      (with-current-buffer (process-buffer proc)
        (parameterize ((*inhibit-read-only* #t))
          (goto-char (process-mark proc))
          ;; Find the last ^M in STRING: ignore everything before it
          ;; and delete the current line.
          ;; A string's elements are code points here (Emacs's are
          ;; characters); `cl-position' compares with `eql', so the
          ;; carriage return is 13, not `#\return'.
          (let ((ret-pos (cl-position 13 string ':from-end #t)))
            (when ret-pos
              (set! string (substring string (+ ret-pos 1)))
              (delete-region (pos-bol) (point))))
          (set! string (magit-process-remove-bogus-errors string))
          (when (eq? (*magit-process-apply-ansi-colors*) 'filter)
            (set! string (ansi-color-apply string)))
          (insert (propertize string 'magit-section
                              (process-get proc 'section)))
          (set-marker (process-mark proc) (point))
          ;; Make sure prompts are matched after removing ^M.
          (magit-process-yes-or-no-prompt proc string)
          (magit-process-username-prompt proc string)
          (magit-process-password-prompt proc string)
          (run-hook-with-args-until-success *magit-process-prompt-functions*
                                            proc string))))

    ;; `magit-process-kill-on-abort' (`magit-process.el:972') is not
    ;; carried: it binds `minibuffer-local-map', which is a plain keymap
    ;; here, not a parameter, and Emacs declares the macro obsolete.

    (define (magit-this-error)
      ;; `defvar-local' (`magit-process.el:1295') is a buffer-local slot
      ;; here; magit-git.scm's `magit-process-finish' caller writes it
      ;; through `set-buffer-local-value!'.
      (buffer-local-value (current-buffer) 'magit-this-error))
    (define (set!magit-this-error value)
      (set-buffer-local-value! (current-buffer) 'magit-this-error value))

    (define *magit-credential-hook* (make-parameter '()))
    (define magit-credential-cache-daemon-process #f)

    (define (magit-process-finish arg . rest)
      ;; Emacs: (ARG &optional PROCESS-BUF _COMMAND-BUF DEFAULT-DIR
      ;; SECTION) (`magit-process.el:1297'); the command buffer is
      ;; discarded by Emacs too.
      (let ((process-buf (and (pair? rest) (car rest)))
            (default-dir (and (pair? rest) (pair? (cdr rest))
                              (pair? (cddr rest)) (caddr rest)))
            (section (and (pair? rest) (pair? (cdr rest))
                          (pair? (cddr rest)) (pair? (cdddr rest))
                          (cadddr rest))))
        (unless (integer? arg)
          (set! process-buf (process-buffer arg))
          (set! default-dir (process-get arg 'default-dir))
          (set! section (process-get arg 'section))
          (set! arg (process-exit-status arg)))
        (dired-uncache default-dir)
        (when (buffer-live-p process-buf)
          (with-current-buffer process-buf
            (magit-process-finish-section section arg)))
        (if (= arg 0)
            (magit-process-unset-mode-line default-dir)
            (let ((msg (magit-process-error-summary process-buf section)))
              (if (*magit-process-display-mode-line-error*)
                  (magit-process-set-mode-line-error-status
                   (or (magit-process-error-tooltip process-buf section) msg))
                  (magit-process-unset-mode-line default-dir))
              (when (buffer-live-p process-buf)
                (with-current-buffer process-buf
                  (let ((status-buf (magit-get-mode-buffer 'magit-status-mode)))
                    (when status-buf
                      (with-current-buffer status-buf
                        (set!magit-this-error msg))))))
              (let ((usage
                     (and (*magit-show-process-buffer-hint*)
                          (let ((keys (where-is-internal 'magit-process-buffer)))
                            (if (pair? keys)
                                (format "Type %s to see %S for details"
                                        (key-description (car keys))
                                        process-buf)
                                (format "See %S for details" process-buf))))))
                (if (*magit-process-raise-error*)
                    (error "Git error: ~a" msg)
                    (message "Git error: %s"
                             (concat msg (and usage
                                              (format " [%s]" usage))))))))
        arg))

    (define (magit-process-finish-section section exit-code)
      ;; Emacs's `let' binds `inhibit-read-only' beside the buffer and the
      ;; marker; without it the exit-code rewrite raises in the process
      ;; buffer, which is read-only.
      (parameterize ((*inhibit-read-only* #t))
        (let ((buffer (current-buffer))
              (marker (oref section start)))
          (goto-char (marker-position marker))
        (save-excursion
          (delete-char 3)
          (set-marker-insertion-type marker #f)
          (insert (propertize (format "%3s" exit-code)
                              'magit-section section
                              'font-lock-face (if (= exit-code 0)
                                                  'magit-process-ok
                                                  'magit-process-ng)))
          (set-marker-insertion-type marker #t))
        (when (eq? (*magit-process-apply-ansi-colors*) #t)
          (ansi-color-apply-on-region (oref section content)
                                      (oref section end)))
        (cond ((= (%pos (oref section end)) (+ (pos-eol) 2))
               (save-excursion
                 (goto-char (+ 1 (pos-eol)))
                 (delete-char -1)
                 (oset section content #f)))
              ((and (= exit-code 0)
                    (not (seq-some (lambda (w) (eq? (window-buffer w) buffer))
                                   (window-list))))
               (magit-section-hide section))))))

    (define (magit-process-display-buffer process)
      (when (process-live-p process)
        (let ((buf (process-buffer process)))
          (cond ((not (buffer-live-p buf)) #f)
                ((= (*magit-process-popup-time*) 0)
                 (if (minibufferp)
                     (switch-to-buffer-other-window buf)
                     (pop-to-buffer buf)))
                ((> (*magit-process-popup-time*) 0)
                 (run-with-timer (*magit-process-popup-time*) #f
                                 (lambda (p)
                                   (let ((buf (and (eq? (process-status p) 'run)
                                                   (process-buffer p))))
                                     (when (buffer-live-p buf)
                                       (if (minibufferp)
                                           (switch-to-buffer-other-window buf)
                                           (pop-to-buffer buf)))))
                                 process))))))

    (define (magit--log-action summary line list)
      (let ((heading #f) (lines #f))
        (cond ((pair? (cdr list))
               (set! lines (map line list))
               (set! heading (funcall summary list)))
              ((set! heading (funcall line (car list))) #f))
        (with-current-buffer (magit-process-buffer #t)
          (goto-char (- (point-max) 1))
          (parameterize ((*inhibit-read-only* #t))
            (magit-insert-section (message)
              (magit-insert-heading (concat "  * " heading))
              (when lines
                (for-each (lambda (l) (insert l "\n")) lines)
                (insert "\n"))))
          (parameterize ((*inhibit-message* #t))
            (when heading
              ;; The C's `lines' starts nil; `(cons heading #f)' would
              ;; be an improper list here and `string-join' refuses it.
              (set! lines (cons heading (if (pair? lines) lines '()))))
            (message (string-join lines "\n"))))))

    ;;----------------------------------------------------------------
    ;; Error summaries - `:1248'
    ;;----------------------------------------------------------------

    (define *magit-process-error-message-regexps*
      (make-parameter
       (list "^\\*ERROR\\*: Canceled by user$"
             "^\\(?:error\\|fatal\\|git\\): \\(.*\\)$"
             "^\\(Cannot rebase:.*\\)$")))

    (define (magit-process-error-summary process-buf section)
      (and (buffer-live-p process-buf)
           (with-current-buffer process-buf
             (and (oref section content)
                  (save-excursion
                    (goto-char (oref section end))
                    (run-hook-wrapped
                     *magit-process-error-message-regexps*
                     (lambda (re)
                       (save-excursion
                         (and (re-search-backward re (oref section start) #t)
                              (match-string 1))))))))))

    (define (magit-process-error-tooltip process-buf section)
      (and (integer? (*magit-process-error-tooltip-max-lines*))
           (> (*magit-process-error-tooltip-max-lines*) 0)
           (buffer-live-p process-buf)
           (with-current-buffer process-buf
             (save-excursion
               (goto-char (or (oref section content) (oref section start)))
               (buffer-substring-no-properties
                (point)
                (let ((end (save-excursion
                             (forward-line (*magit-process-error-tooltip-max-lines*))
                             (if (> (point) (%pos (oref section end)))
                                 (%pos (oref section end))
                                 (point)))))
                  (save-excursion
                    (goto-char end)
                    (when (re-search-backward "[^[:space:]\n]"
                                              (oref section start) #t)
                      (forward-char 1))
                    (point))))))))

    ;;----------------------------------------------------------------
    ;; The process mode line - `:1158'
    ;;----------------------------------------------------------------

    (define magit-mode-line-process-map
      (keymap '*magit-mode-line-process-map*))
    (define-key magit-mode-line-process-map (vector 'mode-line 'mouse-1)
                'magit-process-buffer)

    (define (magit-process-set-mode-line program args)
      "Display the git command (sans arguments) in the mode line."
      (when (equal? program (magit-git-executable))
        (set! args (cadr (magit-process-git-arguments--split program args))))
      (let ((str (concat " " (propertize
                              (concat (file-name-nondirectory program)
                                      (and (pair? args) (concat " " (car args))))
                              'mouse-face 'highlight
                              'keymap magit-mode-line-process-map
                              'help-echo "mouse-1: Show process buffer"
                              'font-lock-face 'magit-mode-line-process))))
        (magit-repository-local-set 'mode-line-process str)
        (for-each (lambda (buf)
                    (with-current-buffer buf
                      (set-buffer-local-value! (current-buffer)
                                               'mode-line-process str)))
                  (magit-mode-get-buffers))
        (force-mode-line-update #t)))

    (define (magit-process-set-mode-line-error-status . rest)
      "Apply an error face to the string set by `magit-process-set-mode-line'."
      (let ((error (and (pair? rest) (car rest)))
            (str (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (set! str (or str (magit-repository-local-get 'mode-line-process)))
        (when str
          (set! error (format "%smouse-1: Show process buffer"
                              (if (string? error)
                                  (concat error "\n\n")
                                  "")))
          (set! str (concat " " (propertize
                                 (substring-no-properties str 1)
                                 'mouse-face 'highlight
                                 'keymap magit-mode-line-process-map
                                 'help-echo error
                                 'font-lock-face 'magit-mode-line-process-error)))
          (magit-repository-local-set 'mode-line-process str)
          (for-each (lambda (buf)
                      (with-current-buffer buf
                        (set-buffer-local-value! (current-buffer)
                                                 'mode-line-process str)))
                    (magit-mode-get-buffers))
          (force-mode-line-update #t)
          (let ((repokey (magit-repository-local-repository)))
            ;; The C's `let*` makes `unset` close over itself; Scheme's
            ;; `let*` evaluates the lambda before the binding exists, so
            ;; it is `letrec`.
            (letrec ((unset (lambda ()
                              (remove-hook *pre-command-hook* unset)
                              (magit-repository-local-set
                               'inhibit-magit-process-unset-mode-line
                               #f repokey))))
              (magit-repository-local-set
               'inhibit-magit-process-unset-mode-line #t repokey)
              (add-hook *pre-command-hook* unset))))))

    (define (magit-process-unset-mode-line-error-status)
      "Remove any current error status from the mode line."
      (let ((status (or (buffer-local-value (current-buffer)
                                            'mode-line-process #f)
                        (magit-repository-local-get 'mode-line-process))))
        (when (and status
                   (eq? (get-text-property 1 'font-lock-face status)
                        'magit-mode-line-process-error))
          (magit-process-unset-mode-line))))

    (define (magit-process-unset-mode-line . directory-arg)
      "Remove the git command from the mode line."
      (let ((directory (or (and (pair? directory-arg) (car directory-arg))
                           (default-directory))))
        (call-with-buffer-local
         'default-directory directory
         (lambda ()
           (unless (magit-repository-local-get
                    'inhibit-magit-process-unset-mode-line)
             (magit-repository-local-set 'mode-line-process #f)
             (for-each (lambda (buf)
                         (with-current-buffer buf
                           (set-buffer-local-value! (current-buffer)
                                                    'mode-line-process #f)))
                       (magit-mode-get-buffers))
             (force-mode-line-update #t))))))

    (add-hook magit-refresh-buffer-hook
              magit-process-unset-mode-line-error-status)

    (define (magit-process-remove-bogus-errors str)
      (save-match-data
        (when (string-match "^\\(\\*ERROR\\*: \\)Canceled by user" str)
          (set! str (replace-match "" #f #f str 1)))
        (when (string-match "^error: There was a problem with the editor.*\n" str)
          (set! str (replace-match "" #f #f str)))
        (when (string-match
               "^Please supply the message using either -m or -F option\\.\n" str)
          (set! str (replace-match "" #f #f str))))
      str)

    (define (magit-maybe-start-credential-cache-daemon)
      "Maybe start a `git-credential-cache--daemon' process."
      ;; Emacs's `unless' answers nil when it skips; Scheme's answers the
      ;; unspecified value, which is true.
      (if (or (not (*magit-credential-cache-daemon-socket*))
              (process-live-p magit-credential-cache-daemon-process)
              (memq magit-credential-cache-daemon-process
                    (list-system-processes)))
          #f
          (begin
            (set! magit-credential-cache-daemon-process
                  (or (let loop ((pids (list-system-processes)))
                        (cond
                         ((null? pids) #f)
                         (else
                          (let* ((pid (car pids))
                                 (attr (process-attributes pid))
                                 (comm (cdr (assq 'comm attr)))
                                 (user (cdr (assq 'user attr))))
                            (if (and comm user
                                     (string=? comm "git-credential-cache--daemon")
                                     (string=? user (user-login-name)))
                                pid
                                (loop (cdr pids)))))))
                      (guard (e (#t ;; Some Git implementations lack the
                                 ;; program; the first failure stops trying.
                                 (remove-hook
                                  *magit-credential-hook*
                                  magit-maybe-start-credential-cache-daemon)
                                 #f))
                        (start-process
                         "git-credential-cache--daemon"
                         " *git-credential-cache--daemon*"
                         (magit-git-executable)
                         "credential-cache--daemon"
                         (*magit-credential-cache-daemon-socket*)))))
            magit-credential-cache-daemon-process)))

    (add-hook *magit-credential-hook*
              magit-maybe-start-credential-cache-daemon)

    (define (magit-process-match-prompt prompts string)
      "Match STRING against PROMPTS and set match data."
      ;; Emacs's `when' answers nil; Scheme's answers the unspecified
      ;; value, which is true.
      (if (seq-some (lambda (p) (string-match p string)) prompts)
          (let ((prompt (match-string-no-properties 0 string)))
            (cond ((string-suffix-p ": " prompt) prompt)
                  ((string-suffix-p ":" prompt) (concat prompt " "))
                  (else (concat prompt ": "))))
          #f))

    (define (magit-process-make-keymap process parent)
      "Remap `abort-minibuffers' to a command that also kills PROCESS."
      (let ((map (keymap '*magit-process-abort-map*)))
        (set-keymap-parent map parent)
        (let ((cmd (lambda ()
                     (ignore-errors (kill-process process))
                     (abort-recursive-edit))))
          (define-key map (kbd "C-g") cmd)
          (define-key map (vector 'remap 'abort-minibuffers) cmd)
          (define-key map (vector 'remap 'abort-recursive-edit) cmd))
        map))

    (define (magit-process-yes-or-no-prompt process string)
      "Forward Yes-or-No prompts to the user."
      (let ((beg (string-match (*magit-process-yes-or-no-prompt-regexp*) string)))
        (when beg
          (process-send-string
           process
           ;; Emacs also rebinds `minibuffer-local-map' and `y-or-n-p-map'
           ;; to a map that kills PROCESS on C-g. This tree has no
           ;; `y-or-n-p-map' variable and `minibuffer-local-map' is a
           ;; plain keymap, not a parameter, so neither can be bound
           ;; dynamically; the prompt is answered through the ordinary
           ;; minibuffer, whose C-g aborts the read (the named departure).
           (if (save-match-data
                 (parameterize ((*max-mini-window-height* 30))
                   (yes-or-no-p (substring string 0 beg))))
               (concat (downcase (match-string-no-properties 1 string)) "\n")
               (concat (downcase (match-string-no-properties 2 string)) "\n"))))))

    (define (magit-process-password-auth-source key)
      "Use `auth-source-search' to get a password."
      (and (string-match "\\`\\(.+\\)@\\([^@]+\\)\\'" key)
           (let* ((user (match-string 1 key))
                  (host (match-string 2 key))
                  (secret
                   (plist-get
                    (car (or (auth-source-search ':max 1 ':host host ':user user)
                             (auth-source-search ':max 1 ':host key)))
                    ':secret)))
             (if (procedure? secret) (secret) secret))))

    (define (magit-process-git-credential-manager-core process string)
      "Authenticate using `git-credential-manager-core'."
      (and (string-match "^option (enter for default): $" string)
           (begin
             (magit-process-buffer)
             ;; Emacs reads a character; the choices are RET, C-j, 1
             ;; and 2.
             (let ((option (format "%c\n"
                                   (read-char-choice
                                    "Option: " '(13 10 49 50)))))
               (insert-before-markers-and-inherit option)
               (process-send-string process option)))))

    (define (magit-process-password-prompt process string)
      "Find a password based on prompt STRING and send it to git."
      (let ((prompt (magit-process-match-prompt
                     (*magit-process-password-prompt-regexps*) string)))
        (when prompt
          (process-send-string
           process
           (concat (or (let ((key (match-string 99 string)))
                         (and key
                              (run-hook-with-args-until-success
                               *magit-process-find-password-functions* key)))
                       (read-passwd prompt))
                   "\n")))))

    (define (magit-process-username-prompt process string)
      "Forward username prompts to the user."
      (let ((prompt (magit-process-match-prompt
                     (*magit-process-username-prompt-regexps*) string)))
        (when prompt
          (process-send-string
           process
           (concat (read-from-minibuffer prompt #f #f #f #f (user-login-name))
                   "\n")))))

    ;;----------------------------------------------------------------
    ;; The seam installations - this library's real bodies
    ;;----------------------------------------------------------------

    (*magit-process-git-function* magit-process-git)
    (*magit-call-git-function* magit-call-git)
    (*magit-process-buffer-function* magit-process-buffer)
    (*magit-process-insert-section-function* magit-process-insert-section)
    (*magit-process-finish-section-function* magit-process-finish-section)
    (*magit-process-environment-function* magit-process-environment)

    ;; The async tranche (start-process, sentinel, filter, prompts,
    ;; credential daemon, mode-line error status) follows; the seam
    ;; parameters above are what makes the synchronous half usable now.
    

    ;; The seam `magit-base` declares, installed as this library
    ;; loads - magit.el's shell commands reach it through the base.
    (*magit-start-process-function* magit-start-process)))
