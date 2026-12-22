;;; autorevert.scm --- Revert buffers when files on disk change -*- scheme -*-
;;
;; A port of GNU Emacs's `lisp/autorevert.el' in the file's order: the
;; two local modes, the global mode, the polling timer, and the file
;; notification path over `(schemacs filenotify)'.
;;
;; Like Emacs on a Linux build with inotify, `file-notify--library' is
;; 'inotify: each Auto-Revert buffer gets a watch and the mode is told
;; by a callback rather than by polling, with the polling timer kept as
;; the fallback (`auto-revert-avoid-polling' says whether polling stops
;; when notification is in use).
;;
;; **Named departure**: `input-pending-p' is ported, but whether input
;; is pending is a fact about the front end's own queue; the front ends
;; install it through `*input-pending-p-function*' (keyboard.scm).
;; `noninteractive' does not exist here and every editor has a display,
;; so the C's noninteractive arms are dead.
;;--------------------------------------------------------------

(define-library (schemacs autorevert)
  (import
    (scheme base)
    (only (guile) while)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs custom) define-custom defgroup
          custom-initialize-default)
    (only (schemacs core byte-run) make-obsolete-variable)
    (only (schemacs core cl-seq) cl-some cl-every)
    (only (schemacs core cl-macs) cl-assert)
    (only (schemacs core rx) rx)
    (only (schemacs core timer) run-with-timer cancel-timer timerp)
    (only (schemacs filenotify) file-notify-add-watch file-notify-rm-watch)
    (only (schemacs keyboard) input-pending-p)
    (only (schemacs buffer)
          *inhibit-read-only* *kill-buffer-hook* major-mode
          buffer-base-buffer buffer-file-name set!buffer-file-name
          buffer-list buffer-live-p buffer-local-value buffer-modified-p
          buffer-name buffer-read-only? current-buffer default-directory
          local-variable-p restore-buffer-modified-p set-buffer-local-value!
          set!buffer-read-only with-current-buffer)
    (only (schemacs editfns)
          eobp goto-char message point-max save-excursion save-restriction
          with-demoted-errors)
    (only (schemacs window) walk-windows)
    (only (schemacs frame) window-buffer window-point set-window-point!)
    (only (schemacs files)
          revert-buffer buffer-stale--default-function *buffer-stale-function*
          buffer-stale-function buffer-auto-revert-by-notification
          *revert-buffer-in-progress*
          *mounted-file-systems* insert-file-contents
          *find-file-hook* *after-set-visited-file-name-hook*
          *before-revert-hook* *after-revert-hook* *before-save-hook*
          y-or-n-p)
    (only (schemacs fileio)
          expand-file-name file-name-nondirectory file-readable-p
          file-symlink-p set-visited-file-modtime
          verify-visited-file-modtime)
    (only (schemacs diredc) file-attribute-size file-attributes)
    (only (schemacs xdisp) file-remote-p)
    (only (schemacs search) save-match-data string-match)
    (only (schemacs timefns) current-time float-time)
    (only (schemacs calendar time-date) time-since)
    (only (schemacs undo) undo-boundary)
    (only (schemacs subr)
          add-hook remove-hook run-hooks delq alist-get assoc-delete-all
          string-prefix-p *after-change-major-mode-hook*)
    (only (schemacs fns) mapcan nreverse nconc string-equal nth concat)
    (only (schemacs data) /=)
    (only (schemacs data) set-default)
    (only (schemacs command) define-command)
    (only (schemacs symbol-props) put))

  (export
   auto-revert-mode auto-revert-tail-mode global-auto-revert-mode
   auto-revert-mode-variable set!auto-revert-mode-variable!
   auto-revert-tail-mode-variable set!auto-revert-tail-mode-variable!
   global-auto-revert-mode-variable
   turn-on-auto-revert-mode turn-on-auto-revert-tail-mode
   *auto-revert-interval* *auto-revert-stop-on-user-input*
   *auto-revert-verbose* *auto-revert-mode-text*
   *auto-revert-tail-mode-text* *global-auto-revert-mode-text*
   *global-auto-revert-non-file-buffers* *global-auto-revert-ignore-modes*
   *auto-revert-load-hook* *auto-revert-check-vc-info*
   *auto-revert-remote-files* *auto-revert-use-notify*
   *auto-revert-notify-exclude-dir-regexp* *auto-revert-avoid-polling*
   *auto-revert-buffer-in-progress*
   auto-revert-timer *auto-revert-buffer-list* auto-revert-remaining-buffers
   auto-revert-mode-hook auto-revert-tail-mode-hook
   global-auto-revert-mode-hook
   auto-revert--buffer-by-watch-descriptor
   auto-revert-notify-watch-descriptor
   set!auto-revert-notify-watch-descriptor
   auto-revert-notify-modified-p set!auto-revert-notify-modified-p
   auto-revert-tail-pos set!auto-revert-tail-pos
   auto-revert--last-time set!auto-revert--last-time
   auto-revert--global-mode set!auto-revert--global-mode
   auto-revert--lockout-timer set!auto-revert--lockout-timer
   global-auto-revert-ignore-buffer
   set!global-auto-revert-ignore-buffer
   auto-revert-debug
   auto-revert-remove-current-buffer auto-revert-find-file-function
   auto-revert-set-visited-file-name auto-revert--global-add-current-buffer
   auto-revert--global-adopt-current-buffer
   auto-revert--global-possibly-adopt-current-buffer
   auto-revert--polled-buffers auto-revert--need-polling-p
   auto-revert-set-timer auto-revert-notify-rm-watch
   auto-revert-notify-add-watch auto-revert-notify-handler
   auto-revert--end-lockout inhibit-auto-revert-buffers
   inhibit-auto-revert auto-revert-active-p auto-revert-handler
   auto-revert-tail-handler auto-revert--buffer-candidates
   auto-revert-buffer auto-revert-buffers)

  (begin

    ;;----------------------------------------------------------------
    ;; Variables - `:119'
    ;;----------------------------------------------------------------

    ;; "These two variables are defined here in addition to within the
    ;; `define-minor-mode' forms below because the modes are mutually
    ;; self-referential." The macro here generates `<mode>-variable`
    ;; accessors and the hook; Emacs's `defvar-local' pair is that stored
    ;; buffer-local flag, which is what a `:permanent-local' variable is.
    (put 'auto-revert-mode 'permanent-local #t)
    (put 'auto-revert-tail-mode 'permanent-local #t)

    (define auto-revert-timer #f)
    ;; ^ "Timer used by Auto-Revert Mode."

    (define-custom *auto-revert-interval* 5
      "Time, in seconds, between Auto-Revert Mode file checks.
The value may be an integer or floating point number.

If a timer is already active, there are two ways to make sure
that the new value will take effect immediately.  You can set
this variable through Custom or you can call the command
`auto-revert-set-timer' after setting the variable.  Otherwise,
the new value will take effect the first time Auto-Revert Mode
calls `auto-revert-set-timer' for internal reasons or in your
next editing session."
      :group 'auto-revert
      :type 'number
      :set (lambda (variable value)
             (set-default variable value)
             (and auto-revert-timer
                  (auto-revert-set-timer))))

    (define-custom *auto-revert-stop-on-user-input* #t
      "When non-nil, user input temporarily interrupts Auto-Revert Mode.
With this setting, Auto-Revert Mode checks for user input after
handling each buffer and does not process any further buffers
\(until the next run of the timer) if user input is available.
When nil, Auto-Revert Mode checks files and reverts buffers,
with quitting disabled, without paying attention to user input.
Thus, with this setting, Emacs might be non-responsive at times."
      :group 'auto-revert
      :type 'boolean)

    (define-custom *auto-revert-verbose* #t
      "When nil, Auto-Revert Mode does not generate any messages.
When non-nil, a message is generated whenever a buffer is reverted."
      :group 'auto-revert
      :type 'boolean)

    (define-custom *auto-revert-mode-text* " ARev"
      "String to display in the mode line when Auto-Revert Mode is active.

\(When the string is not empty, make sure that it has a leading space.)"
      :tag "Auto-Revert Mode Text"
      :group 'auto-revert
      :type 'string)

    (define-custom *auto-revert-tail-mode-text* " Tail"
      "String to display in the mode line when Auto-Revert Tail Mode is active.

\(When the string is not empty, make sure that it has a leading space.)"
      :group 'auto-revert
      :type 'string
      :version "22.1")

    (define-custom *global-auto-revert-mode-text* ""
      "String to display when Global Auto-Revert Mode is active.

The default is nothing since when this mode is active this text doesn't
vary over time, or between buffers.  Hence mode line text
would only waste precious space."
      :group 'auto-revert
      :type 'string)

    (define-custom *global-auto-revert-non-file-buffers* #f
      "When nil, Global Auto-Revert Mode operates only on file-visiting buffers.

When non-nil, both file buffers and buffers with a custom
`revert-buffer-function' and a `buffer-stale-function' are
reverted by Global Auto-Revert Mode.  These include the Buffer
List buffer displayed by `buffer-menu', and Dired buffers showing
complete local directories.  The Buffer List buffer reverts every
`auto-revert-interval' seconds; Dired buffers when the file list of
the main directory changes.  Dired buffers do not auto-revert as
a result of changes in subdirectories, or in the contents, size,
modes, etc., of files.  You may still sometimes want to revert
them manually.

Use this option with care since it could lead to excessive auto-reverts.
For more information, see Info node `(emacs)Auto Revert'."
      :group 'auto-revert
      :type 'boolean
      :link '(info-link "(emacs)Auto Revert"))

    (define-custom *global-auto-revert-ignore-modes* '()
      "List of major modes Global Auto-Revert Mode should not check."
      :group 'auto-revert
      :type '(repeat sexp))

    (define-custom *auto-revert-load-hook* '()
      "Functions to run when Auto-Revert Mode is first loaded."
      :tag "Load Hook"
      :group 'auto-revert
      :type 'hook)
    (make-obsolete-variable 'auto-revert-load-hook
                            "use `with-eval-after-load' instead." "28.1")

    (define-custom *auto-revert-check-vc-info* #f
      "If non-nil Auto-Revert Mode reliably updates version control info.
Auto-Revert Mode updates version control info whenever the buffer
needs reverting, regardless of the value of this variable.
However, the version control state can change without changes to
the work file.  If the change is made from the current Emacs
session, all info is updated.  But if, for instance, a new
version is checked in from outside the current Emacs session, the
version control number in the mode line, as well as other version
control related information, may not be properly updated.  If you
are worried about this, set this variable to a non-nil value.

This currently works by automatically updating the version
control info every `auto-revert-interval' seconds.  Nevertheless,
it should not cause excessive CPU usage on a reasonably fast
machine, if it does not apply to too many version controlled
buffers.  CPU usage depends on the version control system."
      :group 'auto-revert
      :type 'boolean
      :version "22.1")

    (define (global-auto-revert-ignore-buffer)
      ;; GNU Emacs's `global-auto-revert-ignore-buffer' (`autorevert.el`),
      ;; a `defvar-local'. It may also be a predicate.
      ;;--------------------------------------------------------------
      (buffer-local-value (current-buffer) 'global-auto-revert-ignore-buffer #f))
    (define (set!global-auto-revert-ignore-buffer value)
      (set-buffer-local-value! (current-buffer)
                               'global-auto-revert-ignore-buffer value))

    (define-custom *auto-revert-remote-files* #f
      "If nil remote files are not reverted in Auto Revert modes."
      :group 'auto-revert
      :type 'boolean
      :version "24.4")

    (define-custom *auto-revert-use-notify* #t
      "If non-nil Auto-Revert Mode uses file notification functions.
You should set this variable through Custom."
      :group 'auto-revert
      :type 'boolean
      :set (lambda (variable value)
             (set-default variable value)
             (unless value
               (for-each
                (lambda (buf)
                  (with-current-buffer buf
                    (when (auto-revert-notify-watch-descriptor)
                      (auto-revert-notify-rm-watch))))
                (buffer-list))))
      :initialize custom-initialize-default
      :version "24.4")

    (define-custom *auto-revert-notify-exclude-dir-regexp*
      (concat
       ;; No mounted file systems.
       (*mounted-file-systems*)
       ;; No remote files.
       (unless (*auto-revert-remote-files*)
         (rx (| "" (: bol "/" (not (any "/:|")) (1+ (not (any "/|"))) ":")))))
      "Regular expression of directories to be excluded from file notifications."
      :group 'auto-revert
      :type 'regexp
      :version "24.4")

    ;; At file load time the :set runs (the default initializer calls
    ;; it), and `auto-revert-set-timer' is defined further down. Emacs
    ;; guards with `(fboundp 'auto-revert-set-timer)'; a Scheme binding
    ;; cannot be asked that - *mentioning* an unbound module variable
    ;; raises - so the guard is a flag set at the end of this library.
    (define %auto-revert-loaded? #f)

    (define-custom *auto-revert-avoid-polling* #f
      "Non-nil to avoid polling files when notification is available.

Set this variable to a non-nil value to save power by avoiding
polling when possible.  Files on file-systems that do not support
change notifications must match `auto-revert-notify-exclude-dir-regexp'
for Auto-Revert to work properly in this case.  This typically
includes files on network file systems on Unix-like machines,
when those files are modified from another computer.

When nil, buffers in Auto-Revert Mode will always be polled for
changes to their files on disk every `auto-revert-interval'
seconds, in addition to using notification for those files."
      :group 'auto-revert
      :type 'boolean
      :set (lambda (variable value)
             (set-default variable value)
             (when %auto-revert-loaded?
               (auto-revert-set-timer)))
      :version "27.1")

    ;; Internal variables.

    (define *auto-revert-buffer-in-progress* (make-parameter #f))
    ;; ^ `auto-revert-buffer-in-progress': "Non-nil if a
    ;; `auto-revert-buffer' operation is in progress". `auto-revert-buffer'
    ;; `let`-binds it, so it is a parameter.

    (define *auto-revert-buffer-list* (make-parameter '()))
    ;; ^ "List of buffers in Auto-Revert Mode. Note that only Auto-Revert
    ;; Mode, never Global Auto-Revert Mode, adds buffers to this list."
    ;;
    ;; **A parameter**: Magit's `auto-revert-buffers` advice
    ;; `let`-binds it to the filtered list, which is the tree's test for
    ;; a dynamically bound variable.

    (define (auto-revert--global-mode)
      (buffer-local-value (current-buffer) 'auto-revert--global-mode #f))
    (define (set!auto-revert--global-mode value)
      (set-buffer-local-value! (current-buffer) 'auto-revert--global-mode value))

    (define auto-revert-remaining-buffers '())
    ;; ^ "Buffers not checked when user input stopped execution."

    (define (auto-revert-tail-pos)
      (buffer-local-value (current-buffer) 'auto-revert-tail-pos 0))
    (define (set!auto-revert-tail-pos value)
      (set-buffer-local-value! (current-buffer) 'auto-revert-tail-pos value))

    (define (auto-revert-find-file-function)
      (set!auto-revert-tail-pos
       (file-attribute-size (file-attributes (buffer-file-name)))))


    (define auto-revert--buffer-by-watch-descriptor '())
    ;; ^ "An association list mapping notification descriptors to
    ;; buffers."

    (define (auto-revert-notify-watch-descriptor)
      (buffer-local-value (current-buffer) 'auto-revert-notify-watch-descriptor
                          #f))
    (define (set!auto-revert-notify-watch-descriptor value)
      (set-buffer-local-value! (current-buffer)
                               'auto-revert-notify-watch-descriptor value))
    (put 'auto-revert-notify-watch-descriptor 'permanent-local #t)

    (define (auto-revert-notify-modified-p)
      (buffer-local-value (current-buffer) 'auto-revert-notify-modified-p #f))
    (define (set!auto-revert-notify-modified-p value)
      (set-buffer-local-value! (current-buffer)
                               'auto-revert-notify-modified-p value))

    (define (auto-revert--last-time)
      (buffer-local-value (current-buffer) 'auto-revert--last-time 0))
    (define (set!auto-revert--last-time value)
      (set-buffer-local-value! (current-buffer) 'auto-revert--last-time value))

    (define auto-revert-debug #f)
    ;; ^ "Use for debug messages."

    ;;----------------------------------------------------------------
    ;; Functions
    ;;----------------------------------------------------------------

    (define (auto-revert-remove-current-buffer . rest)
      "Remove BUFFER from `auto-revert-buffer-list'.
BUFFER defaults to `current-buffer'."
      (let ((buffer (and (pair? rest) (car rest))))
        (*auto-revert-buffer-list*
         (delq (or buffer (current-buffer)) (*auto-revert-buffer-list*)))))

    (define-minor-mode auto-revert-mode
      "Toggle reverting buffer when the file changes (Auto-Revert Mode).

Auto-Revert Mode is a minor mode that affects only the current
buffer.  When enabled, it reverts the buffer when the file on
disk changes.

When a buffer is reverted, a message is generated.  This can be
suppressed by setting `auto-revert-verbose' to nil.

Reverting can sometimes fail to preserve all the markers in the buffer.
To avoid that, set `revert-buffer-insert-file-contents-function' to
the slower function `revert-buffer-insert-file-contents-delicately'.

Use `global-auto-revert-mode' to automatically revert all buffers.
Use `auto-revert-tail-mode' if you know that the file will only grow
without being changed in the part that is already in the buffer."
      :group 'auto-revert :lighter auto-revert-mode-text
      (if (auto-revert-mode-variable)
          (when (and (not (buffer-base-buffer (current-buffer)))
                     (not (memq (current-buffer)
                                (*auto-revert-buffer-list*))))
            (*auto-revert-buffer-list*
             (cons (current-buffer) (*auto-revert-buffer-list*)))
            (add-hook *kill-buffer-hook*
                      auto-revert-remove-current-buffer #f #t))
          (begin
            (when (auto-revert-notify-watch-descriptor)
              (auto-revert-notify-rm-watch))
            (auto-revert-remove-current-buffer)))
      (auto-revert-set-timer)
      (when (auto-revert-mode-variable)
        (auto-revert-buffer (current-buffer))
        (set!auto-revert-tail-mode-variable! #f)))

    (define-command (turn-on-auto-revert-mode)
      "Turn on Auto-Revert Mode.

This function is designed to be added to hooks, for example:
  (add-hook \\='c-mode-hook #\\='turn-on-auto-revert-mode)"
      (interactive)
      (auto-revert-mode 1))

    (define-minor-mode auto-revert-tail-mode
      "Toggle reverting tail of buffer when the file grows.

When Auto-Revert Tail Mode is enabled, the tail of the file is
constantly followed, as with the shell command `tail -f'.  This
means that whenever the file grows on disk (presumably because
some background process is appending to it from time to time),
this is reflected in the current buffer.

You can edit the buffer and turn this mode off and on again as
you please.  But make sure the background process has stopped
writing before you save the file!

When a buffer is reverted, a message is generated.  This can be
suppressed by setting `auto-revert-verbose' to nil.

Use `auto-revert-mode' for changes other than appends!"
      :group 'find-file :lighter auto-revert-tail-mode-text
      (when (auto-revert-tail-mode-variable)
        (unless (buffer-file-name)
          (auto-revert-tail-mode -1)
          (error "This buffer is not visiting a file"))
        (if (and (buffer-modified-p (current-buffer))
                 (= (auto-revert-tail-pos) 0)
                 (not (y-or-n-p
                       "Buffer is modified, so tail offset may be wrong.  Proceed? ")))
            (auto-revert-tail-mode -1)
            (begin
              ;; a-r-tail-pos stores the size of the file at the time of
              ;; the last revert. After this package loads, it adds a
              ;; find-file-hook to set this variable every time a file is
              ;; loaded...
              (and (= (auto-revert-tail-pos) 0)
                   (not (verify-visited-file-modtime (current-buffer)))
                   (y-or-n-p "File changed on disk, content may be missing.  \
Perform a full revert? ")
                   ;; Use this (not just revert-buffer) for
                   ;; point-preservation.
                   (auto-revert-buffer (current-buffer)))
              ;; else we might reappend our own end when we save
              (add-hook *before-save-hook*
                        (lambda () (auto-revert-tail-mode -1))
                        #f #t)
              (or (local-variable-p 'auto-revert-tail-pos (current-buffer))
                  (set!auto-revert-tail-pos
                   (file-attribute-size
                    (file-attributes (buffer-file-name)))))
              ;; let auto-revert-mode set up the mechanism for us if it
              ;; isn't already
              ;; "`(let ((auto-revert-tail-mode t)) (auto-revert-mode 1))`":
              ;; the `let` is a dynamic binding of the *variable*, so the
              ;; `(setq auto-revert-tail-mode nil)` inside
              ;; `auto-revert-mode` hits the binding and the buffer-local
              ;; value survives. A buffer slot cannot be shadowed that
              ;; way, so it is put back explicitly.
              (or (auto-revert-mode-variable)
                  (let ((saved-tail (auto-revert-tail-mode-variable)))
                    (set!auto-revert-tail-mode-variable! #t)
                    (auto-revert-mode 1)
                    (set!auto-revert-tail-mode-variable! saved-tail)))
              ;; "(setq auto-revert-mode nil)" - the C's last line: the
              ;; mechanism stays set up, but only tail mode reads as on.
              (set!auto-revert-mode-variable! #f)))))

    (define-command (turn-on-auto-revert-tail-mode)
      "Turn on Auto-Revert Tail Mode.

This function is designed to be added to hooks, for example:
  (add-hook \\='my-logfile-mode-hook #\\='turn-on-auto-revert-tail-mode)"
      (interactive)
      (auto-revert-tail-mode 1))

    (define-minor-mode global-auto-revert-mode
      "Toggle Global Auto-Revert Mode.

Global Auto-Revert Mode is a global minor mode that reverts any
buffer associated with a file when the file changes on disk.  Use
`auto-revert-mode' to revert a particular buffer.

If `global-auto-revert-non-file-buffers' is non-nil, this mode
may also revert some non-file buffers, as described in the
documentation of that variable.  It ignores buffers with modes
matching `global-auto-revert-ignore-modes', and buffers with a
non-nil value of `global-auto-revert-ignore-buffer'.

When a buffer is reverted, a message is generated.  This can be
suppressed by setting `auto-revert-verbose' to nil.

This function calls the hook `global-auto-revert-mode-hook'.
It displays the text that `global-auto-revert-mode-text'
specifies in the mode line."
      :global #t :group 'auto-revert :lighter global-auto-revert-mode-text
      (auto-revert-set-timer)
      (if (global-auto-revert-mode-variable)
          ;; Turn global-auto-revert-mode ON.
          (begin
            (for-each
             (lambda (buf)
               (with-current-buffer buf
                 (auto-revert--global-add-current-buffer)))
             (buffer-list))
            ;; Make sure future buffers are added as well.
            (add-hook *find-file-hook*
                      auto-revert--global-adopt-current-buffer)
            ;; To track non-file buffers, we need to listen in to buffer
            ;; creation in general.
            (add-hook *after-change-major-mode-hook*
                      auto-revert--global-possibly-adopt-current-buffer)
            (auto-revert-buffers))
          ;; Turn global-auto-revert-mode OFF.
          (begin
            (remove-hook *after-change-major-mode-hook*
                         auto-revert--global-possibly-adopt-current-buffer)
            (remove-hook *find-file-hook*
                         auto-revert--global-adopt-current-buffer)
            (for-each
             (lambda (buf)
               (with-current-buffer buf
                 (when (auto-revert--global-mode)
                   (set!auto-revert--global-mode #f)
                   (when (and (auto-revert-notify-watch-descriptor)
                              (not (or (auto-revert-mode-variable)
                                       (auto-revert-tail-mode-variable))))
                     (auto-revert-notify-rm-watch)))))
             (buffer-list)))))

    (define (auto-revert--global-add-current-buffer)
      "Set current buffer to be tracked by Global Auto-Revert if appropriate."
      (when (and (not (auto-revert--global-mode))
                 (or (buffer-file-name)
                     (and (*global-auto-revert-non-file-buffers*)
                          (not (string-prefix-p " " (buffer-name)))
                          ;; Any non-file buffer must have a custom
                          ;; `buffer-stale-function' to be tracked, since
                          ;; we wouldn't know when to revert it otherwise.
                          (not (eq? (buffer-stale-function)
                                    buffer-stale--default-function))))
                 (not (memq (major-mode) (*global-auto-revert-ignore-modes*)))
                 (or (not (global-auto-revert-ignore-buffer))
                     (if (procedure? (global-auto-revert-ignore-buffer))
                         (not ((global-auto-revert-ignore-buffer)
                               (current-buffer)))
                         #f)))
        (set!auto-revert--global-mode #t)))

    (define (auto-revert--global-possibly-adopt-current-buffer)
      "Consider tracking current buffer in a running Global Auto-Revert mode.
This tracks buffers if `global-auto-revert-non-file-buffers' is non-nil."
      (when (*global-auto-revert-non-file-buffers*)
        (auto-revert--global-adopt-current-buffer)))

    (define (auto-revert--global-adopt-current-buffer)
      "Consider tracking current buffer in a running Global Auto-Revert mode."
      (auto-revert--global-add-current-buffer)
      (auto-revert-set-timer))

    (define (auto-revert-set-visited-file-name)
      "Update Auto-Revert management of the current buffer.
Called after `set-visited-file-name'."
      (when (auto-revert-notify-watch-descriptor)
        ;; Remove any existing notifier so that we don't track the wrong
        ;; file in case the file name was changed.
        (auto-revert-notify-rm-watch))
      (cond ((global-auto-revert-mode-variable)
             (auto-revert--global-adopt-current-buffer))
            ((or (auto-revert-mode-variable)
                 (auto-revert-tail-mode-variable))
             (auto-revert-set-timer))))

    (define (auto-revert--polled-buffers)
      "List of buffers that need to be polled."
      (cond ((global-auto-revert-mode-variable)
             (mapcan (lambda (buffer)
                       (and (not (and (*auto-revert-avoid-polling*)
                                      (buffer-local-value
                                       'auto-revert-notify-watch-descriptor
                                       buffer)))
                            (or (buffer-local-value
                                 'auto-revert--global-mode buffer)
                                (buffer-local-value 'auto-revert-mode buffer)
                                (buffer-local-value 'auto-revert-tail-mode
                                                    buffer))
                            (list buffer)))
                     (buffer-list)))
            ((*auto-revert-avoid-polling*)
             (mapcan (lambda (buffer)
                       (and (not (buffer-local-value
                                  'auto-revert-notify-watch-descriptor buffer))
                            (list buffer)))
                     (*auto-revert-buffer-list*)))
            (else (*auto-revert-buffer-list*))))

    ;; Same as above in a boolean context, but cheaper.
    (define (auto-revert--need-polling-p)
      "Whether periodic polling is required."
      (cond ((global-auto-revert-mode-variable)
             (or (not (*auto-revert-avoid-polling*))
                 (cl-some
                  (lambda (buffer)
                    (and (not (buffer-local-value
                               'auto-revert-notify-watch-descriptor buffer))
                         (or (buffer-local-value 'auto-revert--global-mode
                                                 buffer)
                             (buffer-local-value 'auto-revert-mode buffer)
                             (buffer-local-value 'auto-revert-tail-mode
                                                 buffer))))
                  (buffer-list))))
            ((*auto-revert-avoid-polling*)
             (not (cl-every
                   (lambda (buffer)
                     (buffer-local-value
                      'auto-revert-notify-watch-descriptor buffer))
                   (*auto-revert-buffer-list*))))
            (else (*auto-revert-buffer-list*))))

    (define-command (auto-revert-set-timer)
      "Restart or cancel the timer used by Auto-Revert Mode.
If such a timer is active, cancel it.  Start a new timer if
Global Auto-Revert Mode is active or if Auto-Revert Mode is active
in some buffer.  Restarting the timer ensures that Auto-Revert Mode
will use an up-to-date value of `auto-revert-interval'."
      (interactive)
      (if (timerp auto-revert-timer)
          (cancel-timer auto-revert-timer))
      (set! auto-revert-timer
            (and (auto-revert--need-polling-p)
                 (run-with-timer (*auto-revert-interval*)
                                 (*auto-revert-interval*)
                                 auto-revert-buffers))))

    (define (auto-revert-notify-rm-watch)
      "Disable file notification for current buffer's associated file."
      (let ((desc
             ;; Don't disable notifications if this is an indirect buffer.
             (and (not (buffer-base-buffer (current-buffer)))
                  (auto-revert-notify-watch-descriptor))))
        (when desc
          (set! auto-revert--buffer-by-watch-descriptor
                (assoc-delete-all desc
                                  auto-revert--buffer-by-watch-descriptor))
          (guard (e (#t #f))
            (file-notify-rm-watch desc))
          (remove-hook *kill-buffer-hook* auto-revert-notify-rm-watch #t)))
      (set!auto-revert-notify-watch-descriptor #f)
      (set!auto-revert-notify-modified-p #f))

    (define (auto-revert-notify-add-watch)
      "Enable file notification for current buffer's associated file."
      ;; We can assume that `auto-revert-notify-watch-descriptor' is nil.
      (unless (or (auto-revert-notify-watch-descriptor)
                  (string-match (*auto-revert-notify-exclude-dir-regexp*)
                                (expand-file-name (default-directory)))
                  (file-symlink-p (or (buffer-file-name)
                                      (default-directory))))
        (let ((file (if (buffer-file-name)
                        (expand-file-name (buffer-file-name)
                                          (default-directory))
                        (expand-file-name (default-directory)))))
          (set!auto-revert-notify-watch-descriptor
           (guard (e (#t #f))
             (file-notify-add-watch
              file
              (if (buffer-file-name)
                  '(change attribute-change)
                  '(change))
              auto-revert-notify-handler)))
          (if (not (auto-revert-notify-watch-descriptor))
              (set-buffer-local-value! (current-buffer)
                                       'auto-revert-use-notify #f)
              (begin
                (set!auto-revert-notify-modified-p #t)
                (set! auto-revert--buffer-by-watch-descriptor
                      (cons (cons (auto-revert-notify-watch-descriptor)
                                  (current-buffer))
                            auto-revert--buffer-by-watch-descriptor))
                (add-hook *kill-buffer-hook*
                          auto-revert-notify-rm-watch #f #t))))))

    ;; If we have file notifications, we want to update the auto-revert
    ;; buffers immediately when a notification occurs...
    (define auto-revert--lockout-interval 2.5)
    ;; ^ "Duration, in seconds, of the Auto-Revert Mode notification
    ;; lockout."

    (define (auto-revert--lockout-timer)
      (buffer-local-value (current-buffer) 'auto-revert--lockout-timer #f))
    (define (set!auto-revert--lockout-timer value)
      (set-buffer-local-value! (current-buffer)
                               'auto-revert--lockout-timer value))

    (define (auto-revert-notify-handler event)
      "Handle an EVENT returned from file notification."
      (with-demoted-errors "Error while auto-reverting: %S"
        (let* ((descriptor (car event))
               (action (nth 1 event))
               (file (nth 2 event))
               (file1 (and (pair? (cdr (cdr (cdr event))))
                           (nth 3 event)))
               (buffer (alist-get descriptor
                                  auto-revert--buffer-by-watch-descriptor
                                  #f #f equal?)))
          ;; Check, that event is meant for us.
          (cl-assert descriptor)
          ;; Since we watch a directory, a file name must be returned.
          (cl-assert (string? file))
          (when (eq? action 'renamed) (cl-assert (string? file1)))
          (when auto-revert-debug
            (message "auto-revert-notify-handler %S" event))

          (when (buffer-live-p buffer)
            (with-current-buffer buffer
              (if (eq? action 'stopped)
                  ;; File notification has stopped.  Continue with polling.
                  (when (or
                         ;; A buffer associated with a file.
                         (and (string? (buffer-file-name))
                              (string-equal
                               (file-name-nondirectory file)
                               (file-name-nondirectory (buffer-file-name))))
                         ;; A buffer without a file, like dired.
                         (not (buffer-file-name)))
                    (auto-revert-notify-rm-watch)
                    ;; Restart the timer if it wasn't running.
                    (unless auto-revert-timer
                      (auto-revert-set-timer)))

                  (when (or
                         ;; A buffer associated with a file.
                         (and (string? (buffer-file-name))
                              (or
                               (and (memq action
                                          '(attribute-changed changed created))
                                    (string-equal
                                     (file-name-nondirectory file)
                                     (file-name-nondirectory
                                      (buffer-file-name))))
                               (and (eq? action 'renamed)
                                    (string-equal
                                     (file-name-nondirectory file1)
                                     (file-name-nondirectory
                                      (buffer-file-name))))))
                         ;; A buffer without a file, like dired.
                         (and (not (buffer-file-name))
                              (memq action '(created renamed deleted))))
                    ;; Mark buffer modified.
                    (set!auto-revert-notify-modified-p #t)

                    ;; Lock out the buffer.
                    (unless (auto-revert--lockout-timer)
                      (set!auto-revert--lockout-timer
                       (run-with-timer
                        auto-revert--lockout-interval #f
                        auto-revert--end-lockout buffer))
                      ;; Revert it when first entry or it was reverted
                      ;; intervals ago.
                      (when (> (float-time
                                (time-since (auto-revert--last-time)))
                               auto-revert--lockout-interval)
                        (auto-revert-buffer buffer))))))))))

    (define (auto-revert--end-lockout buffer)
      "End the lockout period after a notification.
If the buffer needs to be reverted, do it now."
      (when (buffer-live-p buffer)
        (with-current-buffer buffer
          (set!auto-revert--lockout-timer #f)
          (when (auto-revert-notify-modified-p)
            (auto-revert-buffer buffer)))))

    (define inhibit-auto-revert-buffers '())
    ;; ^ "A list of buffers with suppressed auto-revert."

    ;; **The macro's two mutators are procedures**: a `setq` in a macro's
    ;; template, expanded in the caller's module, writes a *module-local
    ;; shadow* of the imported variable rather than the library's (the
    ;; tree's documented `set!`-of-an-import hazard), so the library
    ;; exposes the writes and the template calls them.
    (define (%inhibit-auto-revert-add! buf)
      (set! inhibit-auto-revert-buffers
            (cons buf inhibit-auto-revert-buffers)))

    (define (%inhibit-auto-revert-remove! buf)
      (set! inhibit-auto-revert-buffers
            (delq buf inhibit-auto-revert-buffers)))

    (define (%inhibit-auto-revert-cleanup!)
      (for-each
       (lambda (buf)
         (unless (buffer-live-p buf)
           (set! inhibit-auto-revert-buffers
                 (delq buf inhibit-auto-revert-buffers))))
       inhibit-auto-revert-buffers))

    (define-syntax inhibit-auto-revert
      ;; GNU Emacs's `inhibit-auto-revert' (`autorevert.el`): "Deactivate
      ;; auto-reverting of current buffer temporarily. Run BODY."
      ;;
      ;; `unwind-protect' is `dynamic-wind' here, the tree's spelling.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ body ...)
         (begin
           ;; Cleanup.
           (%inhibit-auto-revert-cleanup!)
           (let ((buf (and (not (memq (current-buffer)
                                      inhibit-auto-revert-buffers))
                           (current-buffer))))
             (dynamic-wind
               (lambda ()
                 (when buf (%inhibit-auto-revert-add! buf)))
               (lambda () body ...)
               (lambda ()
                 (when buf (%inhibit-auto-revert-remove! buf)))))))))

    (define (auto-revert-active-p)
      "Check if auto-revert is active in current buffer."
      (and (or (auto-revert-mode-variable)
               (auto-revert-tail-mode-variable)
               (auto-revert--global-mode))
           (not (memq (current-buffer) inhibit-auto-revert-buffers))))

    (define *vc-refresh-state-function* (make-parameter #f))
    ;; ^ `vc-refresh-state' is `vc-hooks.el`'s and vc is not ported; the
    ;; call `auto-revert-handler' makes is a seam, as with every other
    ;; unported library above this one. `#f` means "no vc here", which is
    ;; Emacs with no vc backend loaded.

    (define (auto-revert-handler)
      "Revert current buffer, if appropriate.
This is an internal function used by Auto-Revert Mode."
      (when auto-revert-debug
        (message "auto-revert-handler %S" (current-buffer)))
      (let* ((buffer (current-buffer))
             (size #f)
             (revert
              (and (or (*auto-revert-remote-files*)
                       (not (file-remote-p (default-directory))))
                   (or (not (auto-revert-notify-watch-descriptor))
                       (auto-revert-notify-modified-p))
                   (not (memq (current-buffer) inhibit-auto-revert-buffers))
                   (if (and (buffer-file-name)
                            (auto-revert-tail-mode-variable))
                       (and (file-readable-p (buffer-file-name))
                            (/= (auto-revert-tail-pos)
                                (begin
                                  (set! size
                                        (file-attribute-size
                                         (file-attributes (buffer-file-name))))
                                  size)))
                       (and (or (auto-revert-mode-variable)
                                (auto-revert--global-mode))
                            ((or (buffer-stale-function)
                                 buffer-stale--default-function)
                             #t)))))
             (eob #f)
             (eoblist '()))
        (when (timerp (auto-revert--lockout-timer))
          (cancel-timer (auto-revert--lockout-timer))
          (set!auto-revert--lockout-timer #f))

        (when revert
          (when (and (*auto-revert-verbose*)
                     (not (eq? revert 'fast)))
            (message "Reverting buffer `%s'" (buffer-name)))
          (set!auto-revert-notify-modified-p #f)
          (set!auto-revert--last-time (current-time))
          ;; If point (or a window point) is at the end of the buffer, we
          ;; want to keep it at the end after reverting.  This allows one
          ;; to tail a file.
          (when (buffer-file-name)
            (set! eob (eobp))
            (walk-windows
             (lambda (window)
               (and (eq? (window-buffer window) buffer)
                    (= (window-point window) (point-max))
                    (set! eoblist (cons window eoblist))))
             'no-mini #t))
          (if (auto-revert-tail-mode-variable)
              (auto-revert-tail-handler size)
              ;; Bind buffer-read-only in case user has done C-x C-q, so as
              ;; not to forget that. (Emacs shadows the variable with a
              ;; `let`; a buffer slot is saved and restored here.)
              (let ((read-only (buffer-read-only? buffer)))
                ;; Bug#23276: When the file has been deleted, keep the
                ;; buffer unchanged.
                (guard (e (#t #f))
                  (revert-buffer 'ignore-auto 'dont-ask))
                (set!buffer-read-only buffer read-only)))
          (when (buffer-file-name)
            (when eob (goto-char (point-max)))
            (for-each (lambda (window)
                        (set-window-point! window (point-max)))
                      eoblist)))
        ;; `preserve-modes' avoids changing the (minor) modes.  But we do
        ;; want to reset the mode for VC, so we do it manually.
        (when (and (not (auto-revert-tail-mode-variable))
                   (or revert (*auto-revert-check-vc-info*)))
          (parameterize ((*revert-buffer-in-progress* #t))
            (when (*vc-refresh-state-function*)
              ((*vc-refresh-state-function*)))))))

    (define (auto-revert-tail-handler size)
      (let ((modified (buffer-modified-p (current-buffer)))
            (file (buffer-file-name)))
        ;; `inhibit-read-only' and `buffer-file-name' are bound by the C
        ;; `let`s: the first so the append is allowed in a read-only
        ;; buffer, the second nil so the "file has changed" checks in
        ;; `insert-file-contents` are skipped.
        (parameterize ((*inhibit-read-only* #t))
          (call-with-buffer-file-name-nil
           (lambda ()
             (when (/= (auto-revert-tail-pos) size)
               (run-hooks *before-revert-hook*)
               (undo-boundary)
               (save-restriction
                 (save-excursion
                   (goto-char (point-max))
                   (insert-file-contents file #f
                                         (and (< (auto-revert-tail-pos) size)
                                              (auto-revert-tail-pos))
                                         size)))
               (run-hooks *after-revert-hook*)
               (undo-boundary)
               (set!auto-revert-tail-pos size)
               (restore-buffer-modified-p modified)))))
        (set-visited-file-modtime)))

    (define (call-with-buffer-file-name-nil thunk)
      ;; Emacs's `(let ((buffer-file-name nil)) ...)' in
      ;; `auto-revert-tail-handler'. `buffer-file-name` is a buffer slot
      ;; here, so it is saved and put back.
      ;;--------------------------------------------------------------
      (let ((saved (buffer-file-name)))
        (dynamic-wind
          (lambda () (set!buffer-file-name (current-buffer) #f))
          thunk
          (lambda () (set!buffer-file-name (current-buffer) saved)))))

    (define (auto-revert--buffer-candidates)
      "Return a prioritized list of buffers to maybe auto-revert."
      (let* ((bufs (delq #f
                         (mapcan
                          (lambda (buf)
                            (and (buffer-live-p buf)
                                 (with-current-buffer buf
                                   (and
                                    (or (not (file-remote-p
                                              (default-directory)))
                                        (file-remote-p (default-directory)
                                                       #f #t))
                                    (list buf)))))
                          (auto-revert--polled-buffers))))
             (remaining '())
             (new '()))
        ;; Partition `bufs' into two halves depending on whether or not
        ;; the buffers are in `auto-revert-remaining-buffers'...
        (for-each
         (lambda (buf)
           (when (memq buf bufs)
             (set! remaining (cons buf remaining))))
         auto-revert-remaining-buffers)
        (for-each
         (lambda (buf)
           (unless (memq buf remaining)
             (set! new (cons buf new))))
         bufs)
        (nreverse (nconc new remaining))))

    (define (auto-revert-buffer buf)
      "Revert a single buffer BUF.

This is performed as specified by Auto-Revert and Global
Auto-Revert Modes."
      (parameterize ((*auto-revert-buffer-in-progress* #t))
        (if (not (buffer-live-p buf))
            (auto-revert-remove-current-buffer buf)
            (with-current-buffer buf
              ;; Test if someone has turned off Auto-Revert Mode in a
              ;; non-standard way, for example by changing major mode.
              (when (and (not (auto-revert-mode-variable))
                         (not (auto-revert-tail-mode-variable)))
                (auto-revert-remove-current-buffer))
              (when (auto-revert-active-p)
                ;; Enable file notification.
                ;; Don't bother creating a notifier for non-file buffers
                ;; unless it explicitly indicates that this works.
                (when (and (*auto-revert-use-notify*)
                           (not (auto-revert-notify-watch-descriptor))
                           (or (buffer-file-name)
                               (buffer-auto-revert-by-notification)))
                  (auto-revert-notify-add-watch))
                (auto-revert-handler))))))

    (define (auto-revert-buffers)
      "Revert buffers as specified by Auto-Revert and Global Auto-Revert Mode.

Should `global-auto-revert-mode' be active all file buffers are checked.

Should `auto-revert-mode' be active in some buffers, those buffers
are checked.

Non-file buffers that have a custom `revert-buffer-function' and
`buffer-stale-function' are reverted either when Auto-Revert
Mode is active in that buffer, or when the variable
`global-auto-revert-non-file-buffers' is non-nil and Global
Auto-Revert Mode is active.

This function stops whenever there is user input.  The buffers not
checked are stored in the variable `auto-revert-remaining-buffers'.

To avoid starvation, the buffers in `auto-revert-remaining-buffers'
are checked first the next time this function is called.

This function is also responsible for removing buffers no longer in
Auto-Revert Mode from `auto-revert-buffer-list', and for canceling
the timer when no buffers need to be checked."
      (save-match-data
        (let ((bufs (auto-revert--buffer-candidates)))
          (while (and (pair? bufs)
                      (not (and (*auto-revert-stop-on-user-input*)
                                (input-pending-p))))
            (auto-revert-buffer (car bufs))
            (set! bufs (cdr bufs)))
          (set! auto-revert-remaining-buffers bufs)
          ;; Check if we should cancel the timer.
          (unless (auto-revert--need-polling-p)
            (when (timerp auto-revert-timer)
              (cancel-timer auto-revert-timer))
            (set! auto-revert-timer #f)))))

    ;; The C's two `add-hook` forms sit here, after both functions, and
    ;; not where Emacs has them: Emacs adds the *symbol* and resolves it
    ;; through the obarray at call time, while `add-hook` here stores the
    ;; procedure and a name is resolved when the form runs. The hooks are
    ;; the same two (`find-file-hook`, `after-set-visited-file-name-hook`)
    ;; and the functions the same two.
    (add-hook *find-file-hook* auto-revert-find-file-function)
    (add-hook *after-set-visited-file-name-hook*
              auto-revert-set-visited-file-name)

    ;; `auto-revert-load-hook` is run at the end of the C file.
    (run-hooks *auto-revert-load-hook*)
    (set! %auto-revert-loaded? #t)

    ))
