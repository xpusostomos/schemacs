(define-library (schemacs eshell em-elecslash)
  ;; GNU Emacs's `lisp/eshell/em-elecslash.el' in file order.
  ;;
  ;; Named departures:
  ;;   * `file-remote-p' in this tree always answers #f until TRAMP is
  ;;     ported (`xdisp.scm'), so the remote arm is inert here; the
  ;;     function is ported whole and will work when `file-remote-p'
  ;;     learns to answer.  `tramp' is therefore not imported.
  ;;   * There is no function obarray: the `(fboundp (intern-soft
  ;;     command))' test is a local helper asking the command table,
  ;;     the current module's bound procedures, and this library's own
  ;;     module, matching esh-cmd's `%eshell-procedure-variable?'.
  ;;   * `set-transient-map' takes its three required arguments here;
  ;;     Emacs's omitted KEEP-PRED and ON-EXIT are `#f' (a one-shot map).
  ;;   * Markers do not do arithmetic here: `eshell-last-output-end' is
  ;;     read through `%pos'.
  ;;   * The keymap's anonymous command is a plain Scheme procedure:
  ;;     this tree's dispatch calls a procedure binding with no
  ;;     arguments when it has no command record (keyboard.scm's
  ;;     `dispatch-action'), so the `(interactive)` form is not needed.
  ;;   * `delete-char' is the tree's command taking its COUNT; KILLFLAG
  ;;     is not carried.

  (import
    (scheme base)
    (only (guile) current-module module-variable variable-bound? variable-ref resolve-module)
    (only (schemacs custom) defgroup)
    (only (schemacs editfns)
          point char-before delete-region insert save-excursion)
    (only (schemacs search) looking-back)
    (only (schemacs core regexp-opt) regexp-opt)
    (only (schemacs syntax) skip-syntax-forward char-syntax)
    (only (schemacs thingatpt) thing-at-point)
    (only (schemacs keymap) make-sparse-keymap define-key)
    (only (schemacs keyboard) set-transient-map)
    (only (schemacs subr) add-hook)
    (only (schemacs cmds) *post-self-insert-hook* beginning-of-line delete-char)
    (only (schemacs marker) markerp marker-position)
    (only (schemacs command) command-record-named)
    (only (schemacs buffer) default-directory)
    (only (schemacs xdisp) file-remote-p)
    (only (schemacs eshell esh-cmd)
          eshell-find-alias-function *eshell-prefer-lisp-functions*)
    (only (schemacs eshell esh-ext) eshell-search-path)
    (only (schemacs eshell esh-mode) eshell-last-output-end))

  (export
   eshell-elecslash-initialize
   eshell-electric-forward-slash)

  (begin

    (defgroup eshell-elecslash ()
      "Electric forward slash in remote Eshells.

This module helps with supplying absolute file name arguments to
remote commands.  After enabling it, typing a forward slash as
the first character of a command line argument will automatically
insert the Tramp prefix, /method:host:.  The automatic insertion
applies only when `default-directory' is remote and the command
is a Lisp function.

The result is that in most cases of supplying absolute file name
arguments to commands you should see the Tramp prefix inserted
automatically only when that's what you'd reasonably expect.
This frees you from having to keep track of whether commands are
Lisp functions or external when typing command line arguments."
      :tag "Electric forward slash"
      :group 'eshell-module)

    (define (%pos x)
      (if (markerp x) (marker-position x) x))

    (define (%eshell-elecslash-fboundp command)
      ;; Emacs's `(fboundp (intern-soft command))': is there a function
      ;; named COMMAND?  There is no function obarray here; this asks
      ;; the command table, the current module, and this library's own
      ;; module (esh-cmd's `%eshell-procedure-variable?').
      (and (string? command)
           (let* ((sym (string->symbol command))
                  (module (current-module))
                  (var (and module (module-variable module sym))))
             (or (command-record-named command)
                 (and var (variable-bound? var)
                      (procedure? (variable-ref var)))
                 (let* ((own (resolve-module '(schemacs eshell em-elecslash) #f))
                        (v (and own (module-variable own sym))))
                   (and v (variable-bound? v)
                        (procedure? (variable-ref v))))
                 #f))))

    (define (eshell-elecslash-initialize)
      "Initialize remote Eshell electric forward slash support."
      (add-hook *post-self-insert-hook*
                eshell-electric-forward-slash #f #t))

    (define (eshell-electric-forward-slash)
      "Implementation of electric forward slash in remote Eshells.

Initializing the `eshell-elecslash' module adds this function to
`post-self-insert-hook'.  Typing / or ~/ as the first character
of a command line argument automatically inserts the Tramp prefix
in the case that `default-directory' is remote and the command is
a Lisp function.  Typing a second forward slash undoes the
insertion."
      (when (and (char-before) (char=? (char-before) #\/))
        (delete-char -1)
        (let ((tilde-before (and (char-before)
                                 (char=? (char-before) #\~)))
              (command (save-excursion
                         (beginning-of-line)
                         (skip-syntax-forward " ")
                         (thing-at-point 'sexp)))
              (prefix (file-remote-p (default-directory))))
          (if (and prefix
                   ;; We can't formally parse the input.  But if there is
                   ;; one of these operators behind us, then looking at
                   ;; the first command would not be sensible.  So be
                   ;; conservative: don't insert the Tramp prefix if there
                   ;; are any of these operators behind us.
                   (not (looking-back (regexp-opt (list "&&" "|" ";"))
                                      (%pos (eshell-last-output-end))))
                   (or (= (point) (%pos (eshell-last-output-end)))
                       (and tilde-before
                            (= (- (point) 1) (%pos (eshell-last-output-end))))
                       (and (or tilde-before
                                (let ((b (char-before)))
                                  (and b (char=? (char-syntax b) #\space))))
                            (or (eshell-find-alias-function command)
                                (and (%eshell-elecslash-fboundp command)
                                     (or (*eshell-prefer-lisp-functions*)
                                         (not (eshell-search-path command))))))))
              (let ((map (make-sparse-keymap))
                    (start (if tilde-before (- (point) 1) (point))))
                (when tilde-before (delete-char -1))
                (insert prefix)
                (unless tilde-before (insert "/"))
                ;; Typing a second slash undoes the insertion, for when
                ;; you really do want to type a local absolute file name.
                (define-key map "/"
                  (lambda ()
                    (delete-region start (point))
                    (insert (if tilde-before "~/" "/"))))
                (set-transient-map map #f #f))
              (insert "/")))))))

