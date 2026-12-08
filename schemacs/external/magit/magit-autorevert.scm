;;; magit-autorevert.scm --- Revert buffers when files in repository change -*- scheme -*-
;;
;; A port of GNU Magit's `lisp/magit-autorevert.el'
;; (<https://github.com/magit/magit>), in the file's order: the options,
;; the globalized mode, the buffer filter predicates and the advice that
;; makes `auto-revert-buffers' honour the filter.
;;
;; **The initializer departure.** Emacs's
;; `magit-auto-revert-mode--initialize` exists for autoloaded and
;; package-managed code: `internal--define-uninitialized-variable`,
;; `load-file-name`, `after-load-functions` and `fmakunbound` are all
;; about a variable being declared before its file is loaded. A library
;; here is loaded directly and its variables are bound at definition, so
;; what is kept is the initializer's *observable* rule (DEPARTURES.md):
;; the mode is on unless Global Auto-Revert Mode is on, it waits for
;; `after-init-hook` when the library is loaded during startup, and an
;; explicit call of the mode command before that hook wins.
;;--------------------------------------------------------------

(define-library (schemacs external magit magit-autorevert)
  (import
    (scheme base)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core easy-mmode) define-globalized-minor-mode)
    (only (schemacs core gv) incf)
    (only (schemacs core nadvice) define-advice)
    (only (schemacs core seq) seq-filter)
    (only (schemacs data) set-default)
    (only (schemacs dispnew) after-init-time)
    (only (schemacs startup) *after-init-hook*)
    (only (schemacs subr) add-hook apply-partially)
    (only (schemacs symbol-props) put)
    (only (schemacs autorevert)
          auto-revert-mode auto-revert-mode-variable auto-revert-mode-hook
          *auto-revert-remote-files*
          global-auto-revert-mode global-auto-revert-mode-variable
          global-auto-revert-mode-hook
          auto-revert-buffers *auto-revert-buffer-list*
          auto-revert-timer auto-revert-set-timer)
    (only (schemacs buffer)
          buffer-file-name buffer-list current-buffer default-directory
          find-buffer-visiting with-current-buffer)
    (only (schemacs fileio) file-readable-p)
    (only (schemacs files) executable-find file-in-directory-p)
    (only (schemacs xdisp) file-remote-p)
    (only (schemacs external magit magit-git)
          magit--git-executable magit-file-tracked-p magit-toplevel))

  (export *auto-revert-buffer-list-filter*
          *magit-auto-revert-tracked-only*
          *magit-auto-revert-immediately*
          magit-auto-revert-mode
          magit-auto-revert-mode-variable
          magit-turn-on-auto-revert-mode-if-desired
          magit-auto-revert-mode--disable
          magit-auto-revert-buffers
          magit-auto-revert-toplevel magit-auto-revert-counter
          magit-auto-revert-buffer-p
          magit-auto-revert-repository-buffer-p)

  (begin

    (defgroup magit-auto-revert ()
      "Revert buffers when files in repository change."
      :link '(custom-group-link auto-revert)
      :group 'auto-revert
      :group 'magit-essentials
      :group 'magit-modes)

    ;;----------------------------------------------------------------
    ;; Options
    ;;----------------------------------------------------------------

    (define-custom *auto-revert-buffer-list-filter* #f
      "Filter that determines which buffers `auto-revert-buffers' reverts.

This option is provided by Magit, which also advises
`auto-revert-buffers' to respect it.  Magit users who do not turn
on the local mode `auto-revert-mode' themselves, are best served
by setting the value to `magit-auto-revert-repository-buffer-p'.

However the default is nil, so as not to disturb users who do use
the local mode directly.  If you experience delays when running
Magit commands, then you should consider using one of the
predicates provided by Magit - especially if you also use Tramp.

Users who do turn on `auto-revert-mode' in buffers in which Magit
doesn't do that for them, should likely not use any filter.
Users who turn on `global-auto-revert-mode', do not have to worry
about this option, because it is disregarded if the global mode
is enabled."
      :group 'auto-revert
      :group 'magit-auto-revert
      :type '(radio (const :tag "No filter" nil)
                    function))

    ;; The `:set` calls the mode command, which is defined further down;
    ;; Emacs guards with `bound-and-true-p` and `featurep`. Mentioning an
    ;; unbound Scheme module variable raises, so the guards are the load
    ;; flag and the variable test, in that order.
    (define %magit-autorevert-loaded? #f)

    (define-custom *magit-auto-revert-tracked-only* #t
      "Whether `magit-auto-revert-mode' only reverts tracked files."
      :group 'magit-auto-revert
      :type 'boolean
      :set (lambda (var val)
             (set-default var val)
             (when (and %magit-autorevert-loaded?
                        (magit-auto-revert-mode-variable))
               (magit-auto-revert-mode -1)
               (magit-auto-revert-mode))))

    (define-custom *magit-auto-revert-immediately* #t
      "Whether Magit reverts buffers immediately.

If this is non-nil and either `global-auto-revert-mode' or
`magit-auto-revert-mode' is enabled, then Magit immediately
reverts buffers by explicitly calling `auto-revert-buffers'
after running Git for side-effects.

If `auto-revert-use-notify' is non-nil (and file notifications
are actually supported), then `magit-auto-revert-immediately'
does not have to be non-nil, because the reverts happen
immediately anyway.

If `magit-auto-revert-immediately' and `auto-revert-use-notify'
are both nil, then reverts happen after `auto-revert-interval'
seconds of user inactivity.  That is not desirable."
      :group 'magit-auto-revert
      :type 'boolean)

    ;;----------------------------------------------------------------
    ;; Mode
    ;;----------------------------------------------------------------

    (define %magit-auto-revert-mode-explicitly-set? #f)
    ;; ^ Whether the mode command has been called by the time the
    ;; initializer's `after-init-hook` entry runs. Emacs knows because
    ;; its variable is *unbound* until then, and a call binds it.

    (define (magit-auto-revert-mode--initialize symbol value)
      ;; GNU Magit's `magit-auto-revert-mode--initialize'
      ;; (`magit-autorevert.el:111'). Its autoload/package arms are not
      ;; carried (see the file header): what both arms end in is
      ;; `custom-initialize-set`, which sets the standard value and, for
      ;; a global minor mode, runs its command through the recorded
      ;; `custom-set` function.
      ;;--------------------------------------------------------------
      (define (initialize-now)
        (set-default symbol value)
        (when value
          (magit-auto-revert-mode 1)))
      (if after-init-time
          (initialize-now)
          ;; "Delay activation in case the user disables the mode after
          ;; loading this library but still during startup."
          (add-hook *after-init-hook*
                    (lambda ()
                      (unless %magit-auto-revert-mode-explicitly-set?
                        (initialize-now))))))

    (define (magit-turn-on-auto-revert-mode-if-desired . rest)
      (let ((file (and (pair? rest) (car rest))))
        (cond
         (file
          (let ((buffer (find-buffer-visiting file)))
            (when buffer
              (with-current-buffer buffer
                (magit-turn-on-auto-revert-mode-if-desired)))))
         ((and (not (auto-revert-mode-variable)) ; see #3014
               (not (global-auto-revert-mode-variable)) ; see #3460
               (buffer-file-name)
               (or (*auto-revert-remote-files*) ; see #5422
                   (not (file-remote-p (buffer-file-name))))
               (file-readable-p (buffer-file-name))
               ;; `(require 'magit-process)`: this library imports it.
               (executable-find (magit--git-executable) #t)
               (magit-toplevel)
               (or (not (*magit-auto-revert-tracked-only*))
                   (magit-file-tracked-p (buffer-file-name))))
          (auto-revert-mode 1)))))

    (define-globalized-minor-mode magit-auto-revert-mode auto-revert-mode
      magit-turn-on-auto-revert-mode-if-desired
      :group 'magit-auto-revert)

    ;; Emacs's `:init-value (not (or global-auto-revert-mode
    ;; noninteractive))' with `:initialize #'magit-auto-revert-mode--initialize'.
    ;; `noninteractive` does not exist and every editor is interactive;
    ;; the global mode's value is asked now, as the expression would.
    (magit-auto-revert-mode--initialize
     'magit-auto-revert-mode
     (not (global-auto-revert-mode-variable)))

    ;; The flag the initializer's late entry reads: an explicit call of
    ;; the command during startup wins, as a bound variable does in Emacs.
    ;; Guile has no `&rest` in a lambda list, so a variadic advice's
    ;; list is the symbol `args` (Emacs's list here is `(&rest _)`).
    (define-advice magit-auto-revert-mode (:before args remember-explicit)
      (set! %magit-auto-revert-mode-explicitly-set? #t))

    (define (magit-auto-revert-mode--disable)
      "When enabling `global-auto-revert-mode', disable `magit-auto-revert-mode'."
      (when (and (global-auto-revert-mode-variable)
                 (magit-auto-revert-mode-variable))
        (magit-auto-revert-mode -1)))

    (add-hook global-auto-revert-mode-hook magit-auto-revert-mode--disable)

    (put 'magit-auto-revert-mode 'function-documentation
         "Toggle Magit Auto Revert mode.

Magit Auto Revert mode is a global minor mode that reverts
buffers associated with a file that is located inside a Git
repository when the file changes on disk.")

    (define (magit-auto-revert-buffers)
      (when (and (*magit-auto-revert-immediately*)
                 (or (global-auto-revert-mode-variable)
                     (and (magit-auto-revert-mode-variable)
                          (*auto-revert-buffer-list*))))
        (parameterize ((*auto-revert-buffer-list-filter*
                        (or (*auto-revert-buffer-list-filter*)
                            magit-auto-revert-repository-buffer-p)))
          (auto-revert-buffers))))

    (define magit-auto-revert-toplevel #f)

    (define magit-auto-revert-counter 1)
    ;; ^ "Incremented each time `auto-revert-buffers' is called."
    ;; A plain variable: only this library's advice and predicate read
    ;; and write it.

    (define (magit-auto-revert-buffer-p buffer)
      "Return non-nil if BUFFER visits a file inside the current repository.
The current repository is the one containing `default-directory'.
If there is no current repository, then return t for any BUFFER."
      (magit-auto-revert-repository-buffer-p buffer #t))

    (define (magit-auto-revert-repository-buffer-p buffer . rest)
      "Return non-nil if BUFFER visits a file inside the current repository.
The current repository is the one containing `default-directory'.
If there is no current repository, then return FALLBACK (which
defaults to nil) for any BUFFER."
      (let ((fallback (and (pair? rest) (car rest))))
        ;; Call `magit-toplevel' just once per cycle.
        (unless (and magit-auto-revert-toplevel
                     (= (cdr magit-auto-revert-toplevel)
                        magit-auto-revert-counter))
          ;; `(require 'magit-process)`: this library imports it.
          (set! magit-auto-revert-toplevel
                (cons (or (magit-toplevel) 'no-repo)
                      magit-auto-revert-counter)))
        (let ((top (car magit-auto-revert-toplevel)))
          (if (eq? top 'no-repo)
              fallback
              ;; `(buffer-local-value 'default-directory buffer)`: Emacs's
              ;; slot read; here the directory is computed from the
              ;; buffer, so the read is `with-current-buffer`.
              (let ((dir (with-current-buffer buffer (default-directory))))
                (and (equal? (file-remote-p dir)
                             (file-remote-p top))
                     ;; ^ `tramp-handle-file-in-directory-p' lacks this
                     ;; optimization.
                     (file-in-directory-p dir top)))))))

    (define-advice auto-revert-buffers (:around (fn) buffer-list-filter)
      (incf magit-auto-revert-counter)
      (if (or (global-auto-revert-mode-variable)
              (not (*auto-revert-buffer-list*))
              (not (*auto-revert-buffer-list-filter*)))
          (fn)
          ;; "`(let ((auto-revert-buffer-list ...)) ...)'": the edited
          ;; list is bound as a parameter so the advice applies to this
          ;; call only.
          (begin
            (parameterize ((*auto-revert-buffer-list*
                            (seq-filter (*auto-revert-buffer-list-filter*)
                                        (*auto-revert-buffer-list*))))
              (fn))
            (unless auto-revert-timer
              (auto-revert-set-timer)))))

    (set! %magit-autorevert-loaded? #t)

    ))
