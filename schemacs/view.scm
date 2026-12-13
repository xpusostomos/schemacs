(define-library (schemacs view)
  ;; This library mirrors GNU Emacs's `lisp/view.el': the View minor
  ;; mode - peruse a file or buffer without editing it.
  ;;
  ;; The file's own naming rule is kept: `View-' is the prefix of the
  ;; commands that have a key binding, `view-' of the functions that do
  ;; not (`view.el:33'). The mode is entered and left through
  ;; `view-mode-enter' and `view-mode-exit'.
  ;;
  ;; **Two departures imposed by this tree's keymaps.** A keymap here
  ;; holds command *values*, so `define-key' must run after the commands
  ;; it binds (the rule `dired.el:2481` documents in dired.scm). But
  ;; `define-minor-mode` reads its `:keymap` when the mode is defined,
  ;; and Emacs's file puts the map first and the commands after. So the
  ;; map is created (empty, labelled) where the C creates it, the mode is
  ;; defined after it, and the bindings are added at the end of the
  ;; file. That is a departure in *ordering*, not in behaviour.
  ;;
  ;; Not carried, and named rather than faked:
  ;;
  ;;   * **the two register keys**: `view-mode-map`'s `m'
  ;;     (`point-to-register') and `'` (`register-to-point') belong to
  ;;     register.el, which is not ported.
  ;;   * `view-window-size`'s `window-line-height` path: that DEFUN
  ;;     (`xdisp.c`) is not ported; the fallback the C itself names -
  ;;     `window-body-height` - is the answer, and with per-face fonts a
  ;;     body row is a screen line here too.
  ;;   * `view-old-Helper-return-blurb` is carried as the buffer-local
  ;;     pair it is and marked obsolete, but nothing reads it (the
  ;;     Helper package it was for is long gone; the C only declares it).
  ;;   * the `declare (obsolete ...)` forms on `view-mode-enable` and
  ;;     `view-mode-disable` are `define-obsolete-function-alias` and
  ;;     `make-obsolete`, which this tree has.
  ;;
  ;; `view-read-only` is `files.el:815`'s variable, but its reader is
  ;; `simple.el`'s `read-only-mode`, and `simple.scm` is below
  ;; `files.scm` - so it lives in simple.scm (with a placement note) and
  ;; this library imports it.

  (import
    (scheme base)
    (scheme char)
    (only (guile) caddr floor)
    (only (schemacs custom) define-custom defgroup)
    (prefix (schemacs keymap) km:)
    (only (schemacs keymap) define-key)
    (only (schemacs command)
          define-command current-prefix-arg prefix-numeric-value)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs core byte-run)
          define-obsolete-function-alias make-obsolete)
    (only (schemacs buffer)
          buffer-file-name buffer-local-value buffer-modified-p get-buffer
          buffer-name buffer-read-only? current-buffer local-variable-p
          kill-local-variable major-mode set!buffer-read-only
          set-buffer-local-value! call-with-buffer-local
          *change-major-mode-hook*)
    (only (schemacs editfns)
          eobp format forward-line goto-char line-end-position message point
          point-max point-min save-excursion string-to-char)
    ;; `substitute-command-keys` and `describe-mode` are the help
    ;; library's; `isearch-forward`/`-backward` the search's.
    (only (schemacs help) substitute-command-keys)
    (only (schemacs help-fns) describe-mode)
    (only (schemacs isearch) isearch-forward isearch-backward)
    (only (schemacs simple)
          beginning-of-buffer beginning-of-line end-of-buffer end-of-line
          exchange-point-and-mark
          mark push-mark pop-mark set-mark-command digit-argument
          negative-argument scroll-up-command scroll-down-command what-line
          *next-screen-context-lines* view-read-only view-read-only-p
          *this-command* *view-mode-active-function*
          *view-mode-enter-function* *view-exit-and-edit-function*)
    (only (schemacs window)
          get-buffer-window-list pop-to-buffer pop-up-frames quit-window
          scroll-error-top-bottom switch-to-buffer)
    (only (schemacs frame)
          recenter selected-window set-window-parameter window-parameter
          window-body-height window-buffer)
    (only (schemacs files)
          find-file-noselect get-file-buffer kill-buffer file-exists-p
          revert-buffer)
    (only (schemacs fileio)
          verify-visited-file-modtime file-name-nondirectory-part)
    (only (schemacs keyboard) sit-for)
    ;; `add-hook`/`remove-hook` are `subr.el`'s; `kbd` is how the map's
    ;; keys are spelled.
    (only (schemacs subr) add-hook remove-hook kbd)
    (only (schemacs dispnew) ding)
    (only (schemacs buffer)
          make-overlay move-overlay delete-overlay overlay-put)
    (only (schemacs search)
          looking-at match-beginning match-end re-search-forward)
    (only (schemacs xdisp) pos-visible-in-window-p)
    (only (schemacs minibuffer) yes-or-no-p)
    (only (schemacs intervals) get)
    (only (schemacs eval) funcall)
    )

  (export
   view-mode view-mode-variable view-mode-hook
   view-file view-file-other-window view-file-other-frame
   view-buffer view-buffer-other-window view-buffer-other-frame
   view-mode-enter view-mode-exit view-mode-disable
   view-mode-enable
   View-exit View-exit-and-edit View-leave View-quit View-quit-all
   View-kill-and-leave
   View-goto-percent View-goto-line View-back-to-mark
   View-scroll-to-buffer-end
   View-scroll-page-forward View-scroll-page-backward
   View-scroll-page-forward-set-page-size
   View-scroll-page-backward-set-page-size
   View-scroll-line-forward View-scroll-line-backward
   View-scroll-half-page-forward View-scroll-half-page-backward
   View-revert-buffer-scroll-page-forward
   View-search-regexp-forward View-search-regexp-backward
   View-search-last-regexp-forward View-search-last-regexp-backward
   view-search view-search-no-match-lines
   view-window-size view-recenter view-page-size-default
   view-set-half-page-size-default
   view-mode-map kill-buffer-if-not-modified
   view-highlight-face view-scroll-auto-exit
   view-try-extend-at-buffer-end view-exits-all-viewing-windows
   view-inhibit-help-message
   view-page-size view-half-page-size view-last-regexp
   view-exit-action view-overlay view-old-buffer-read-only
   *view-no-disable-on-exit*)

  (begin

    (defgroup view ()
      "Peruse file or buffer without editing."
      :link '(function-link view-mode)
      :link '(custom-manual "(emacs)Misc File Ops")
      :group 'text)
    ;; ^ GNU Emacs's `defgroup view` (`view.el:48`). The `:link` values
    ;; are the C's; the Customize UI that displays them is not ported
    ;; (`custom.scm`'s header names the tranche).

    (define-custom view-highlight-face 'highlight
      "The face used for highlighting the match found by View mode search."
      :type 'face :group 'view)

    (define-custom view-scroll-auto-exit #f
      "Non-nil means scrolling past the end of buffer exits View mode.
A value of nil means attempting to scroll past the end of the buffer,
only rings the bell and gives a message on how to leave."
      :type 'boolean :group 'view)

    (define-custom view-try-extend-at-buffer-end #f
      "Non-nil means try to load more of file when reaching end of buffer.
This variable is mainly intended to be temporarily set to non-nil by
the F command in `view-mode', but you can set it to t if you want the action
for all scroll commands in view mode."
      :type 'boolean :group 'view)

    (define-custom view-exits-all-viewing-windows #f
      "Non-nil means restore all windows used to view buffer.
Commands that restore windows when finished viewing a buffer,
apply to all windows that display the buffer and have restore
information.  If `view-exits-all-viewing-windows' is nil, only
the selected window is considered for restoring."
      :type 'boolean :group 'view)

    (define-custom view-inhibit-help-message #f
      "Non-nil inhibits the help message shown upon entering View mode.
This setting takes effect only when View mode is entered via an
interactive command; otherwise the help message is not shown."
      :type 'boolean :group 'view :version "22.1")

    ;; The buffer-locals. Emacs's `defvar-local`s are a getter and a
    ;; setter over the current buffer's slot here, as every buffer-local
    ;; that is not a user option is.
    (define (view-old-buffer-read-only)
      (buffer-local-value (current-buffer) 'view-old-buffer-read-only #f))
    (define (set!view-old-buffer-read-only value)
      (set-buffer-local-value! (current-buffer) 'view-old-buffer-read-only value))

    (define (view-page-size)
      (buffer-local-value (current-buffer) 'view-page-size #f))
    (define (set!view-page-size value)
      (set-buffer-local-value! (current-buffer) 'view-page-size value))

    (define (view-half-page-size)
      (buffer-local-value (current-buffer) 'view-half-page-size #f))
    (define (set!view-half-page-size value)
      (set-buffer-local-value! (current-buffer) 'view-half-page-size value))

    (define (view-last-regexp)
      (buffer-local-value (current-buffer) 'view-last-regexp #f))
    (define (set!view-last-regexp value)
      (set-buffer-local-value! (current-buffer) 'view-last-regexp value))

    (define (view-exit-action)
      (buffer-local-value (current-buffer) 'view-exit-action #f))
    (define (set!view-exit-action value)
      (set-buffer-local-value! (current-buffer) 'view-exit-action value))

    (define (view-overlay)
      (buffer-local-value (current-buffer) 'view-overlay #f))
    (define (set!view-overlay value)
      (set-buffer-local-value! (current-buffer) 'view-overlay value))

    (define (view-old-Helper-return-blurb)
      (buffer-local-value (current-buffer) 'view-old-Helper-return-blurb #f))
    (define (set!view-old-Helper-return-blurb value)
      (set-buffer-local-value! (current-buffer) 'view-old-Helper-return-blurb
                               value))
    (make-obsolete 'view-old-Helper-return-blurb #f "29.1")

    (define *view-no-disable-on-exit* (make-parameter #f))
    ;; ^ GNU Emacs's `view-no-disable-on-exit` (`view.el:116`): "If
    ;; non-nil, View mode \"exit\" commands don't actually disable View
    ;; mode. Instead, these commands just switch buffers or windows." A
    ;; defvar that commands `let`-bind, so a parameter.

    ;;----------------------------------------------------------------
    ;; The keymap
    ;;------------------------------------------------------------------
    ;; The C's `defvar-keymap view-mode-map` (`view.el:128`). The
    ;; bindings are at the end of this file, because `define-key` holds a
    ;; command's value and the commands are defined below - see the
    ;; library header. The label is what `substitute-command-keys`
    ;; resolves `\<view-mode-map>` through.
    (define view-mode-map (km:keymap '*view-mode-map*))

    ;;----------------------------------------------------------------
    ;; Commands that enter or exit view mode.
    ;;------------------------------------------------------------------

    (define (kill-buffer-if-not-modified buf)
      "Like `kill-buffer', but does nothing if buffer BUF is modified."
      ;; GNU Emacs's `kill-buffer-if-not-modified` (`view.el:195`).
      ;;--------------------------------------------------------------
      (let ((buf (get-buffer buf)))
        (and buf (not (buffer-modified-p buf))
             (kill-buffer buf))))

    (define-command (view-file file)
      "View FILE in View mode, returning to previous buffer when done.
Emacs commands editing the buffer contents are not available; instead, a
special set of commands (mostly letters and punctuation) are defined for
moving around in the buffer.
Space scrolls forward, Delete scrolls backward.
For a list of all View commands, type H or h while viewing.

This command runs the normal hook `view-mode-hook'."
      (interactive "fView file: ")
      ;; GNU Emacs's `view-file` (`view.el:202`).
      ;;--------------------------------------------------------------
      (unless (file-exists-p file) (error "%s does not exist" file))
      (let ((had-a-buf (get-file-buffer file))
            (buffer (find-file-noselect file)))
        (view-buffer buffer
                     (and (not had-a-buf) kill-buffer-if-not-modified))))

    (define-command (view-file-other-window file)
      "View FILE in View mode in another window.
When done, return that window to its previous buffer, and kill the
buffer visiting FILE if unmodified and if it wasn't visited before.

Emacs commands editing the buffer contents are not available; instead,
a special set of commands (mostly letters and punctuation)
are defined for moving around in the buffer.
Space scrolls forward, Delete scrolls backward.
For a list of all View commands, type H or h while viewing.

This command runs the normal hook `view-mode-hook'.

If this command needs to split the current window, it by default obeys
the user options `split-height-threshold' and `split-width-threshold',
when it decides whether to split the window horizontally or vertically."
      (interactive "fIn other window view file: ")
      ;; GNU Emacs's `view-file-other-window` (`view.el:218`).
      ;;--------------------------------------------------------------
      (unless (file-exists-p file) (error "%s does not exist" file))
      (let ((had-a-buf (get-file-buffer file))
            (buf-to-view (find-file-noselect file)))
        (view-buffer-other-window buf-to-view #f
                                  (and (not had-a-buf)
                                       kill-buffer-if-not-modified))))

    (define-command (view-file-other-frame file)
      "View FILE in View mode in another frame.
When done, kill the buffer visiting FILE if unmodified and if it wasn't
visited before; also, maybe delete other frame and/or return to previous
buffer.

Emacs commands editing the buffer contents are not available; instead,
a special set of commands (mostly letters and punctuation)
are defined for moving around in the buffer.
Space scrolls forward, Delete scrolls backward.
For a list of all View commands, type H or h while viewing.

This command runs the normal hook `view-mode-hook'."
      (interactive "fIn other frame view file: ")
      ;; GNU Emacs's `view-file-other-frame` (`view.el:243`).
      ;;--------------------------------------------------------------
      (unless (file-exists-p file) (error "%s does not exist" file))
      (let ((had-a-buf (get-file-buffer file))
            (buf-to-view (find-file-noselect file)))
        (view-buffer-other-frame buf-to-view #f
                                 (and (not had-a-buf)
                                      kill-buffer-if-not-modified))))

    (define-command (view-buffer buffer . rest)
      "View BUFFER in View mode, returning to previous buffer when done.
Emacs commands editing the buffer contents are not available; instead, a
special set of commands (mostly letters and punctuation) are defined for
moving around in the buffer.
Space scrolls forward, Delete scrolls backward.
For a list of all View commands, type H or h while viewing.

This command runs the normal hook `view-mode-hook'.

Optional argument EXIT-ACTION is either nil or a function with buffer as
argument.  This function is called when finished viewing buffer.  Use
this argument instead of explicitly setting `view-exit-action'.

Do not set EXIT-ACTION to `kill-buffer' when BUFFER visits a
file: Users may suspend viewing in order to modify the buffer.
Exiting View mode will then discard the user's edits.  Setting
EXIT-ACTION to `kill-buffer-if-not-modified' avoids this.

This function does not enable View mode if the buffer's major mode
has a `special' mode-class, because such modes usually have their
own View-like bindings."
      (interactive "bView buffer: ")
      ;; GNU Emacs's `view-buffer` (`view.el:266`).
      ;;--------------------------------------------------------------
      (let ((exit-action (and (pair? rest) (car rest))))
        (switch-to-buffer buffer)
        (if (eq? (get (major-mode) 'mode-class) 'special)
            (message "Not using View mode because the major mode is special")
            (view-mode-enter #f exit-action))))

    (define-command (view-buffer-other-window buffer . rest)
      "View BUFFER in View mode in another window.
Emacs commands editing the buffer contents are not available;
instead, a special set of commands (mostly letters and
punctuation) are defined for moving around in the buffer.
Space scrolls forward, Delete scrolls backward.
For a list of all View commands, type H or h while viewing.

This command runs the normal hook `view-mode-hook'.

Optional argument NOT-RETURN is ignored.

Optional argument EXIT-ACTION is either nil or a function with buffer as
argument.  This function is called when finished viewing buffer.  Use
this argument instead of explicitly setting `view-exit-action'.

This function does not enable View mode if the buffer's major mode
has a `special' mode-class, because such modes usually have their
own View-like bindings.

If this command needs to split the current window, it by default obeys
the user options `split-height-threshold' and `split-width-threshold',
when it decides whether to split the window horizontally or vertically."
      (interactive "bIn other window view buffer:\nP")
      ;; GNU Emacs's `view-buffer-other-window` (`view.el:295`). The C's
      ;; `(let ((pop-up-windows t)) ...)` is not carried - `pop-up-windows`
      ;; is not ported; `pop-to-buffer` already displays in another
      ;; window, which is what the binding asked for.
      ;;--------------------------------------------------------------
      (let ((exit-action (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (pop-to-buffer buffer #t)
        (if (eq? (get (major-mode) 'mode-class) 'special)
            (message "Not using View mode because the major mode is special")
            (view-mode-enter #f exit-action))))

    (define-command (view-buffer-other-frame buffer . rest)
      "View BUFFER in View mode in another frame.
Emacs commands editing the buffer contents are not available;
instead, a special set of commands (mostly letters and
punctuation) are defined for moving around in the buffer.
Space scrolls forward, Delete scrolls backward.
For a list of all View commands, type H or h while viewing.

This command runs the normal hook `view-mode-hook'.

Optional argument NOT-RETURN is ignored.

Optional argument EXIT-ACTION is either nil or a function with buffer as
argument.  This function is called when finished viewing buffer.  Use
this argument instead of explicitly setting `view-exit-action'.

This function does not enable View mode if the buffer's major mode
has a `special' mode-class, because such modes usually have their
own View-like bindings."
      (interactive "bView buffer in other frame: \nP")
      ;; GNU Emacs's `view-buffer-other-frame` (`view.el:326`): the C
      ;; `let`-binds `pop-up-frames` around `pop-to-buffer`, which is a
      ;; parameter here and so is bound with `parameterize`.
      ;;--------------------------------------------------------------
      (let ((exit-action (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (parameterize ((pop-up-frames #t))
          (pop-to-buffer buffer #t))
        (if (eq? (get (major-mode) 'mode-class) 'special)
            (message "Not using View mode because the major mode is special")
            (view-mode-enter #f exit-action))))

    ;; GNU Emacs's `view-mode` (`view.el:353`). Its body is the two
    ;; helpers below, as in the C.
    (define-minor-mode view-mode
      "Toggle View mode, a minor mode for viewing text but not editing it.

When View mode is enabled, commands that do not change the buffer
contents are available as usual.  Kill commands save text but
do not delete it from the buffer.  Most other commands beep and
tell the user that the buffer is read-only.

\\<view-mode-map>

The following additional commands are provided.  Most commands
take prefix arguments.  Page commands default to \"page size\"
lines which is almost a whole window, or number of lines set by
\\[View-scroll-page-forward-set-page-size] or \\[View-scroll-page-backward-set-page-size].
Half page commands default to and set \"half page size\" lines
which initially is half a window full.  Search commands default
to a repeat count of one.

H, h, ?	 This message.
Digits	provide prefix arguments.
\\[negative-argument]	negative prefix argument.
\\[beginning-of-buffer]	move to the beginning of buffer.
>	move to the end of buffer.
\\[View-scroll-to-buffer-end]	scroll so that buffer end is at last line of window.
SPC	scroll forward \"page size\" lines.
	  With prefix scroll forward prefix lines.
DEL, S-SPC  scroll backward \"page size\" lines.
	      With prefix scroll backward prefix lines.
\\[View-scroll-page-forward-set-page-size]	like  \\[View-scroll-page-forward]  but with prefix sets \"page size\" to prefix.
\\[View-scroll-page-backward-set-page-size]	like  \\[View-scroll-page-backward]  but with prefix sets \"page size\" to prefix.
\\[View-scroll-half-page-forward]	scroll forward \"half page size\" lines.  With prefix, sets
	  \"half page size\" to prefix lines and scrolls forward that much.
\\[View-scroll-half-page-backward]	scroll backward \"half page size\" lines.  With prefix, sets
	  \"half page size\" to prefix lines and scrolls backward that much.
RET, LFD  scroll forward one line.  With prefix scroll forward prefix line(s).
y	scroll backward one line.  With prefix scroll backward prefix line(s).
\\[View-revert-buffer-scroll-page-forward]	revert-buffer if necessary and scroll forward.
	  Use this to view a changing file.
\\[what-line]	prints the current line number.
\\[View-goto-percent]	goes prefix argument (default 100) percent into buffer.
\\[View-goto-line]	goes to line given by prefix argument (default first line).
.	set the mark.
x	exchanges point and mark.
\\[View-back-to-mark]	return to mark and pops mark ring.
	  Mark ring is pushed at start of every successful search and when
	  jump to line occurs.  The mark is set on jump to buffer start or end.
\\[point-to-register]	save current position in character register.
\\='	go to position saved in character register.
s	do forward incremental search.
r	do reverse incremental search.
\\[View-search-regexp-forward]	searches forward for regular expression, starting after current page.
	  ! and @ have a special meaning at the beginning of the regexp.
	  ! means search for a line with no match for regexp.  @ means start
	  search at beginning (end for backward search) of buffer.
\\	searches backward for regular expression, starting before current page.
\\[View-search-last-regexp-forward]	searches forward for last regular expression.
p	searches backward for last regular expression.
\\[View-quit]	quit View mode, restoring this window and buffer to previous state.
	  \\[View-quit] is the normal way to leave view mode.
\\[View-exit]	exit View mode but stay in current buffer.  Use this if you started
	  viewing a buffer (file) and find out you want to edit it.
	  This command restores the previous read-only status of the buffer.
\\[View-exit-and-edit]	exit View mode, and make the current buffer editable
	  even if it was not editable before entry to View mode.
\\[View-quit-all]	quit View mode, restoring all windows to previous state.
\\[View-leave]	quit View mode and maybe switch buffers, but don't kill this buffer.
\\[View-kill-and-leave]	quit View mode, kill current buffer and go back to other buffer.

The effect of \\[View-leave], \\[View-quit] and \\[View-kill-and-leave] depends on how view-mode was entered.  If it was
entered by view-file, view-file-other-window, view-file-other-frame, or
\\[dired-view-file] \\(\\[view-file], \\[view-file-other-window],
\\[view-file-other-frame], or the Dired mode v command),
then \\[View-quit] will try to kill the current buffer.
If view-mode was entered from another buffer, by \\[view-buffer],
\\[view-buffer-other-window], \\[view-buffer-other frame], \\[view-file],
\\[view-file-other-window], or \\[view-file-other-frame],
then \\[View-leave], \\[View-quit] and \\[View-kill-and-leave] will return to that buffer.

Entry to view-mode runs the normal hook `view-mode-hook'."
      :lighter " View" :keymap view-mode-map
      (if (view-mode-variable) (view--enable) (view--disable)))

    (define (view--enable)
      ;; GNU Emacs's `view--enable` (`view.el:438`). "Always leave view
      ;; mode before changing major mode. This is to guarantee that the
      ;; buffer-read-only variable is restored."
      ;;--------------------------------------------------------------
      (add-hook *change-major-mode-hook* view--disable #f #t)
      (set!view-page-size #f)
      (set!view-half-page-size #f)
      (set!view-old-buffer-read-only (buffer-read-only? (current-buffer)))
      (set!buffer-read-only (current-buffer) #t)
      ;; "Make reverting the buffer preserve unreadableness."
      (set-buffer-local-value! (current-buffer) 'read-only-mode--state #t))

    (define-obsolete-function-alias view-mode-enable view-mode "24.4")

    (define (view-mode-disable)
      "Turn off View mode."
      ;; GNU Emacs's `view-mode-disable` (`view.el:451`), obsolete there
      ;; since 24.4; the alias above is the other half.
      ;;--------------------------------------------------------------
      (view-mode -1))

    (define (view--disable)
      ;; GNU Emacs's `view--disable` (`view.el:456`).
      ;;--------------------------------------------------------------
      (remove-hook *change-major-mode-hook* view--disable #t)
      (and (view-overlay) (delete-overlay (view-overlay)))
      ;; "Calling read-only-mode while View mode is enabled sets
      ;; view-read-only to t as a buffer-local variable after exiting
      ;; View mode. ... Canceling View mode in any other way should
      ;; cancel that, too, so that View mode stays off if read-only-mode
      ;; is called."
      (if (local-variable-p 'view-read-only)
          (kill-local-variable 'view-read-only))
      ;; "Reset the read-only state memory as well, so that
      ;; 'revert-buffer' won't make the buffer read-only again."
      (if (local-variable-p 'read-only-mode--state)
          (set-buffer-local-value! (current-buffer) 'read-only-mode--state #f))
      (if (buffer-read-only? (current-buffer))
          (set!buffer-read-only (current-buffer)
                                (view-old-buffer-read-only))))

    (define (view-mode-enter . rest)
      "Enter View mode and set up exit from view mode depending on optional arguments.
Optional argument QUIT-RESTORE if non-nil must specify a valid
entry for quitting and restoring any window showing the current
buffer.  This entry replaces any parameter installed by
`display-buffer' and is used by `view-mode-exit'.

Optional argument EXIT-ACTION, if non-nil, must specify a
function that takes a buffer as argument.  This function will be
called by `view-mode-exit'.

For a list of all View commands, type H or h while viewing.

This function runs the normal hook `view-mode-hook'."
      ;; GNU Emacs's `view-mode-enter` (`view.el:475`).
      ;;--------------------------------------------------------------
      (let ((quit-restore (and (pair? rest) (car rest)))
            (exit-action (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (when quit-restore
          (for-each (lambda (window)
                      (set-window-parameter window 'quit-restore quit-restore))
                    (get-buffer-window-list #f #f #t)))
        (when exit-action
          (set!view-exit-action exit-action))
        (unless (view-mode-variable)
          (view-mode 1)
          (when (and (not (view-inhibit-help-message))
                     ;; "Avoid spamming the echo area if `view-mode' is
                     ;; entered non-interactively, e.g., in a temporary
                     ;; buffer (bug#44629)."
                     (*this-command*))
            (message "%s"
                     (substitute-command-keys
                      "View mode: type \\[help-command] for help, \\[describe-mode] for commands, \\[View-quit] to quit."))))))

    (define (view-mode-exit . rest)
      "Exit View mode in various ways.
If all arguments are nil, remove the current buffer from the
selected window using the `quit-restore' information associated
with the selected window.  If optional argument ALL-WINDOWS or
`view-exits-all-viewing-windows' are non-nil, remove the current
buffer from all windows showing it.

Optional argument EXIT-ONLY non-nil means just exit `view-mode'
\(unless `view-no-disable-on-exit' is non-nil) but do not change
the associations of any windows with the current buffer.

EXIT-ACTION, if non-nil, must specify a function that is called
with the current buffer as argument and is called after disabling
`view-mode' and removing any associations of windows with the
current buffer."
      ;; GNU Emacs's `view-mode-exit` (`view.el:508`).
      ;;--------------------------------------------------------------
      (let ((exit-only (and (pair? rest) (car rest)))
            (exit-action (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (all-windows (and (pair? rest) (pair? (cdr rest))
                              (pair? (cddr rest)) (caddr rest))))
        (when (view-mode-variable)
          (let ((buffer (window-buffer (selected-window))))
            (unless (or (*view-no-disable-on-exit*)
                        ;; "When `view-read-only' is non-nil, we don't
                        ;; want to leave a buffer read-only but not in
                        ;; `view-mode'."
                        (and (view-read-only-p) (view-old-buffer-read-only)))
              (view-mode -1))
            (unless exit-only
              (cond
               ((or all-windows (view-exits-all-viewing-windows))
                (for-each (lambda (window) (quit-window #f window))
                          (get-buffer-window-list)))
               ((eq? (window-buffer (selected-window)) (current-buffer))
                (quit-window)))
              (when exit-action
                (funcall exit-action buffer)))))))

    (define-command (View-exit)
      "Exit View mode but stay in current buffer."
      (interactive '())
      ;; GNU Emacs's `View-exit` (`view.el:543`). Its `let` of
      ;; `view-read-only` is a buffer-local binding here - the variable
      ;; has a buffer-local half, and `call-with-buffer-local` is the
      ;; dynamic binding of that.
      ;;--------------------------------------------------------------
      (call-with-buffer-local
       'view-read-only #f
       (lambda ()
         (parameterize ((*view-no-disable-on-exit* #f))
           (view-mode-exit #t)))))

    (define-command (View-exit-and-edit)
      "Exit View mode and make the current buffer editable."
      (interactive '())
      ;; GNU Emacs's `View-exit-and-edit` (`view.el:551`).
      ;;--------------------------------------------------------------
      (call-with-buffer-local
       'view-old-buffer-read-only #f
       (lambda ()
         (parameterize ((*view-no-disable-on-exit* #f))
           (view-mode-exit #t)))))

    (define-command (View-leave)
      "Quit View mode and maybe switch buffers, but don't kill this buffer."
      (interactive '())
      ;; GNU Emacs's `View-leave` (`view.el:558`).
      (view-mode-exit))

    (define-command (View-quit)
      "Quit View mode, trying to restore window and buffer to previous state.
Maybe kill this buffer.  Try to restore selected window to previous state
and go to previous buffer or window."
      (interactive '())
      ;; GNU Emacs's `View-quit` (`view.el:563`).
      (view-mode-exit #f (view-exit-action)))

    (define-command (View-quit-all)
      "Quit View mode, trying to restore windows and buffers to previous state.
Maybe kill current buffer.  Try to restore all windows viewing buffer to
previous state and go to previous buffer or window."
      (interactive '())
      ;; GNU Emacs's `View-quit-all` (`view.el:570`).
      (view-mode-exit #f (view-exit-action) #t))

    (define-command (View-kill-and-leave)
      "Quit View mode, kill current buffer and return to previous buffer."
      (interactive '())
      ;; GNU Emacs's `View-kill-and-leave` (`view.el:577`).
      (view-mode-exit #f (or (view-exit-action) kill-buffer) #t))

    ;;----------------------------------------------------------------
    ;; Some help routines.
    ;;------------------------------------------------------------------

    (define (view-window-size)
      ;; GNU Emacs's `view-window-size` (`view.el:585`): "Return the
      ;; height of the current window, excluding the mode line." The C's
      ;; first arm is `window-line-height`, which is not ported; its own
      ;; fallback is `(1- (window-height))`, and `window-body-height` is
      ;; that quantity here (it excludes the mode and tab lines).
      ;;--------------------------------------------------------------
      (window-body-height (selected-window)))

    (define (view-recenter)
      ;; GNU Emacs's `view-recenter` (`view.el:608`): "Recenter point in
      ;; window and redisplay normally." The C's `'(1)` is a cons, which
      ;; `recenter` reads as the bare `C-u` - center point.
      ;;--------------------------------------------------------------
      (recenter '(1)))

    (define (view-page-size-default lines)
      "If LINES is nil, 0, or larger than `view-window-size', return nil.
Otherwise, return LINES."
      ;; GNU Emacs's `view-page-size-default` (`view.el:612`).
      ;;--------------------------------------------------------------
      (and lines
           (not (= 0 (begin (set! lines (prefix-numeric-value lines)) lines)))
           (<= (abs lines)
               (abs (- (view-window-size) (*next-screen-context-lines*))))
           (abs lines)))

    (define (view-set-half-page-size-default lines)
      "Get and maybe set half page size."
      ;; GNU Emacs's `view-set-half-page-size-default` (`view.el:621`).
      ;;--------------------------------------------------------------
      (if (not lines)
          (or (view-half-page-size) (quotient (view-window-size) 2))
          (begin
            (set!view-half-page-size
             (if (= 0 (begin (set! lines (prefix-numeric-value lines)) lines))
                 (quotient (view-window-size) 2)
                 (view-page-size-default lines)))
            (view-half-page-size))))

    ;;----------------------------------------------------------------
    ;; Commands for moving around in the buffer.
    ;;------------------------------------------------------------------

    (define-command (View-goto-percent . rest)
      "Move to end (or prefix PERCENT) of buffer in View mode.
Display is centered at point.
Also set the mark at the position where point was."
      (interactive "P")
      ;; GNU Emacs's `View-goto-percent` (`view.el:633`).
      ;;--------------------------------------------------------------
      (let ((percent (and (pair? rest) (car rest))))
        (push-mark)
        (goto-char
         (if percent
             (+ (point-min)
                (floor (* (- (point-max) (point-min)) 0.01
                          (max 0 (min 100 (prefix-numeric-value percent))))))
             (point-max)))
        (view-recenter)))

    (define-command (View-goto-line . rest)
      "Move to first (or prefix LINE) line in View mode.
Display is centered at LINE.
Also set the mark at the position where point was."
      (interactive "p")
      ;; GNU Emacs's `View-goto-line` (`view.el:658`).
      ;;--------------------------------------------------------------
      (let ((line (or (and (pair? rest) (car rest)) 1)))
        (push-mark)
        (goto-char (point-min))
        (forward-line (- line 1))
        (view-recenter)))

    (define-command (View-back-to-mark)
      "Return to last mark set in View mode, else beginning of file.
Display that line at the center of the window.
This command pops the mark ring, so that successive
invocations return to earlier marks."
      (interactive '())
      ;; GNU Emacs's `View-back-to-mark` (`view.el:668`).
      ;;--------------------------------------------------------------
      (goto-char (or (mark #t) (point-min)))
      (pop-mark)
      (view-recenter))

    (define (view-scroll-lines lines backward default maxdefault)
      ;; GNU Emacs's `view-scroll-lines` (`view.el:678`): "This function
      ;; does the job for all the scrolling commands." If LINES is 0 or
      ;; nil, scroll DEFAULT lines (if DEFAULT is nil, scroll by one
      ;; page). If MAXDEFAULT is non-nil, scroll no more than a window.
      ;;--------------------------------------------------------------
      (if (or (not lines) (= 0 (begin (set! lines (prefix-numeric-value lines))
                                      lines)))
          (set! lines default))
      (when (and lines (< lines 0))
        (set! backward (not backward))
        (set! lines (- lines)))
      (when (and maxdefault lines (> lines (view-window-size)))
        (set! lines #f))
      (cond
       (backward (scroll-down-command lines))
       ((view-really-at-end)
        (if (view-scroll-auto-exit)
            (View-quit)
            (begin
              (ding)
              (view-end-message))))
       (else
        (scroll-up-command lines)
        (if (view-really-at-end) (view-end-message)))))

    (define (view-really-at-end)
      "Return non-nil if buffer end visible.  Maybe revert buffer and test."
      ;; GNU Emacs's `view-really-at-end` (`view.el:699`).
      ;;--------------------------------------------------------------
      (and (or (not (scroll-error-top-bottom)) (eobp))
           (pos-visible-in-window-p (point-max))
           (let ((buf (current-buffer))
                 (bufname (buffer-name (current-buffer)))
                 (file (buffer-file-name (current-buffer))))
             (or (not (view-try-extend-at-buffer-end))
                 (not file)
                 (verify-visited-file-modtime buf)
                 (not (file-exists-p file))
                 ;; The C's `when` here is in value position: nil when
                 ;; the buffer is unmodified, which is what lets the
                 ;; following `or` arm run. The unspecified value is
                 ;; true in Scheme, so it is an explicit `if`.
                 (if (buffer-modified-p buf)
                     (begin
                       (set! file (file-name-nondirectory-part file))
                       (not (yes-or-no-p
                             (format "File %s changed on disk.  Discard your edits%s? "
                                     file
                                     (if (string=? bufname file)
                                         ""
                                         (string-append " in " bufname))))))
                     #f)
                 (begin
                   (revert-buffer #t #t #t)
                   (pos-visible-in-window-p (point-max)))))))

    (define (view-end-message)
      "Tell that we are at end of buffer."
      ;; GNU Emacs's `view-end-message` (`view.el:722`).
      ;;--------------------------------------------------------------
      (goto-char (point-max))
      (if (window-parameter (selected-window) 'quit-restore)
          (message "End of buffer.  Type %s to quit viewing."
                   (substitute-command-keys
                    (if (view-scroll-auto-exit)
                        "\\[View-scroll-page-forward]"
                        "\\[View-quit]")))
          (message "End of buffer")))

    (define-command (View-scroll-to-buffer-end)
      "Scroll backward or forward so that buffer end is at last line of window."
      (interactive '())
      ;; GNU Emacs's `View-scroll-to-buffer-end` (`view.el:732`).
      ;;--------------------------------------------------------------
      (let ((p (if (pos-visible-in-window-p (point-max)) (point) #f)))
        (goto-char (point-max))
        (recenter -1)
        (and p (goto-char p))))

    (define-command (View-scroll-page-forward . rest)
      "Scroll \"page size\" or prefix LINES lines forward in View mode.
Exit if end of text is visible and `view-scroll-auto-exit' is non-nil.
\"page size\" is whole window full, or number of lines set by
\\[View-scroll-page-forward-set-page-size] or
\\[View-scroll-page-backward-set-page-size].
If LINES is more than a window-full, only the last window-full is shown."
      (interactive "P")
      ;; GNU Emacs's `View-scroll-page-forward` (`view.el:740`).
      (view-scroll-lines (and (pair? rest) (car rest)) #f
                         (view-page-size-default (view-page-size)) #f))

    (define-command (View-scroll-page-backward . rest)
      "Scroll \"page size\" or prefix LINES lines backward in View mode.
See also `View-scroll-page-forward'."
      (interactive "P")
      ;; GNU Emacs's `View-scroll-page-backward` (`view.el:750`).
      (view-scroll-lines (and (pair? rest) (car rest)) #t
                         (view-page-size-default (view-page-size)) #f))

    (define-command (View-scroll-page-forward-set-page-size . rest)
      "Scroll forward LINES lines in View mode, setting the \"page size\".
This is the number of lines which \\[View-scroll-page-forward] and
\\[View-scroll-page-backward] scroll by default.
If LINES is omitted or = 0, sets \"page size\" to window height and
scrolls forward that much, otherwise scrolls forward LINES lines and sets
\"page size\" to the minimum of window height and the absolute value of LINES.
See also `View-scroll-page-forward'."
      (interactive "P")
      ;; GNU Emacs's `View-scroll-page-forward-set-page-size`
      ;; (`view.el:756`).
      ;;--------------------------------------------------------------
      (let ((lines (and (pair? rest) (car rest))))
        (view-scroll-lines
         lines #f
         (begin (set!view-page-size (view-page-size-default lines))
                (view-page-size))
         #f)))

    (define-command (View-scroll-page-backward-set-page-size . rest)
      "Scroll backward prefix LINES lines in View mode, setting the \"page size\".
See also `View-scroll-page-forward-set-page-size'."
      (interactive "P")
      ;; GNU Emacs's `View-scroll-page-backward-set-page-size`
      ;; (`view.el:769`).
      ;;--------------------------------------------------------------
      (let ((lines (and (pair? rest) (car rest))))
        (view-scroll-lines
         lines #t
         (begin (set!view-page-size (view-page-size-default lines))
                (view-page-size))
         #f)))

    (define-command (View-scroll-line-forward . rest)
      "Scroll forward one line (or prefix LINES lines) in View mode.
See also `View-scroll-page-forward', but note that scrolling is limited
to minimum of LINES and one window-full."
      (interactive "P")
      ;; GNU Emacs's `View-scroll-line-forward` (`view.el:777`).
      (view-scroll-lines (and (pair? rest) (car rest)) #f 1 #t))

    (define-command (View-scroll-line-backward . rest)
      "Scroll backward one line (or prefix LINES lines) in View mode.
See also `View-scroll-line-forward'."
      (interactive "P")
      ;; GNU Emacs's `View-scroll-line-backward` (`view.el:784`).
      (view-scroll-lines (and (pair? rest) (car rest)) #t 1 #t))

    (define-command (View-scroll-half-page-forward . rest)
      "Scroll forward a \"half page\" (or prefix LINES) lines in View mode.
If LINES is not omitted, the \"half page size\" is set to the minimum of
window height and the absolute value of LINES.
LINES=0 resets \"half page size\" to half window height."
      (interactive "P")
      ;; GNU Emacs's `View-scroll-half-page-forward` (`view.el:790`).
      ;;--------------------------------------------------------------
      (let ((lines (and (pair? rest) (car rest))))
        (view-scroll-lines lines #f
                           (view-set-half-page-size-default lines) #t)))

    (define-command (View-scroll-half-page-backward . rest)
      "Scroll backward a \"half page\" (or prefix LINES) lines in View mode.
See also `View-scroll-half-page-forward'."
      (interactive "P")
      ;; GNU Emacs's `View-scroll-half-page-backward` (`view.el:798`).
      ;;--------------------------------------------------------------
      (let ((lines (and (pair? rest) (car rest))))
        (view-scroll-lines lines #t
                           (view-set-half-page-size-default lines) #t)))

    (define-command (View-revert-buffer-scroll-page-forward . rest)
      "Scroll forward, reverting buffer if needed, in View mode.
If buffer has not been changed and the corresponding file is newer, first
revert the buffer, then scroll.
This command is useful if you are viewing a changing file.

The prefix argument LINES says how many lines to scroll.
If you don't specify a prefix argument, it uses the number of lines set by
\\[View-scroll-page-forward-set-page-size] or
\\[View-scroll-page-backward-set-page-size].
If LINES is more than a window-full, only the last window-full is shown."
      (interactive "P")
      ;; GNU Emacs's `View-revert-buffer-scroll-page-forward`
      ;; (`view.el:804`). The C's two `let` bindings are dynamic, so they
      ;; are `parameterize`s here.
      ;;--------------------------------------------------------------
      (parameterize ((view-scroll-auto-exit #f)
                     (view-try-extend-at-buffer-end #t))
        (view-scroll-lines (and (pair? rest) (car rest)) #f
                           (view-page-size-default (view-page-size)) #f)))

    (define-command (View-search-regexp-forward n regexp)
      "Search forward for first (or prefix Nth) occurrence of REGEXP in View mode.

Displays line found at center of window.  Sets mark at starting position and
pushes mark ring.

Characters @ and ! are special at the beginning of REGEXP.  They modify
the search rather than become part of the pattern searched for.
@ means search all the buffer i.e. start search at the beginning of buffer.
! means search for a line that contains no match for the pattern.
If REGEXP is empty or only consist of these control characters, then
an earlier remembered REGEXP is used, otherwise REGEXP is remembered
for use by later search commands.

The variable `view-highlight-face' controls the face that is used
for highlighting the match that is found."
      (interactive "p\nsSearch forward (regexp): ")
      ;; GNU Emacs's `View-search-regexp-forward` (`view.el:820`).
      (view-search n regexp))

    (define-command (View-search-regexp-backward n regexp)
      "Search backward for first (or prefix Nth) occurrence of REGEXP in View mode.

Displays line found at center of window.  Sets mark at starting position and
pushes mark ring.

Characters @ and ! are special at the beginning of REGEXP.  They modify
the search rather than become part of the pattern searched for.
@ means search all the buffer i.e. start search at the end of buffer.
! means search for a line that contains no match for the pattern.
If REGEXP is empty or only consist of these control characters, then
an earlier remembered REGEXP is used, otherwise REGEXP is remembered
for use by later search commands.

The variable `view-highlight-face' controls the face that is used
for highlighting the match that is found."
      (interactive "p\nsSearch backward (regexp): ")
      ;; GNU Emacs's `View-search-regexp-backward` (`view.el:839`).
      (view-search (- n) regexp))

    (define-command (View-search-last-regexp-forward n)
      "Search forward for first (or prefix Nth) instance of last regexp in View mode.
Displays line found at center of window.  Sets mark at starting position and
pushes mark ring.

The variable `view-highlight-face' controls the face that is used
for highlighting the match that is found."
      (interactive "p")
      ;; GNU Emacs's `View-search-last-regexp-forward` (`view.el:858`).
      (view-search n #f))

    (define-command (View-search-last-regexp-backward n)
      "Search backward for first (or prefix Nth) instance of last regexp in View mode.
Displays line found at center of window.  Sets mark at starting position and
pushes mark ring.

The variable `view-highlight-face' controls the face that is used
for highlighting the match that is found."
      (interactive "p")
      ;; GNU Emacs's `View-search-last-regexp-backward` (`view.el:868`).
      (view-search (- n) #f))

    (define (view-search times regexp)
      ;; GNU Emacs's `view-search` (`view.el:878`): "This function does
      ;; the job for all the View-search- commands." If TIMES is
      ;; negative search backwards. If REGEXP is nil use
      ;; `view-last-regexp'. Characters "!" and "@" have a special
      ;; meaning at the beginning of REGEXP and are removed before the
      ;; search; "!" means search for lines with no match, "@" means
      ;; search in the whole buffer.
      ;;--------------------------------------------------------------
      (let ((where #f) (no #f) (end #f) (ln #f))
        (cond
         ((and regexp (> (string-length regexp) 0)
               (or (not (memv (string-to-char regexp)
                              (list (char->integer #\!) (char->integer #\@))))
                   (begin
                     (if (member (substring regexp 0 2) '("!@" "@!"))
                         (begin
                           (set! end #t)
                           (set! no #t)
                           (set! ln 2))
                         (begin
                           (set! end
                                 (= (char->integer #\@)
                                    (string-to-char regexp)))
                           (set! no (not end))
                           (set! ln 1)))
                     (> (string-length
                         (begin (set! regexp (substring regexp ln)) regexp))
                        0))))
          (set!view-last-regexp (if no (list regexp) regexp)))
         ((pair? (view-last-regexp))
          (set! regexp (car (view-last-regexp)))
          (unless (begin (set! no (not no)) no)
            (set!view-last-regexp regexp)))
         ((view-last-regexp)
          (set! regexp (view-last-regexp))
          (if no (set!view-last-regexp (list regexp))))
         (else (error "No previous View-mode search")))
        (save-excursion
          (if end
              (goto-char (if (< times 0) (point-max) (point-min)))
              (if (< times 0)
                  (beginning-of-line)
                  (end-of-line)))
          (if (if no
                  (view-search-no-match-lines times regexp)
                  (re-search-forward regexp #f #t times))
              (set! where (point))))
        (if where
            (begin
              (push-mark)
              (goto-char where)
              (if (view-overlay)
                  (move-overlay (view-overlay)
                                (match-beginning 0) (match-end 0))
                  (set!view-overlay
                   (make-overlay (match-beginning 0) (match-end 0))))
              (overlay-put (view-overlay) 'face (view-highlight-face))
              (beginning-of-line)
              (view-recenter))
            (begin
              (message "Can't find occurrence %d of %s%s"
                       times (if no "no " "") regexp)
              (sit-for 4)))))

    ;; "This is the dumb approach, looking at each line. The original
    ;; version of this function looked like it might have been trying to
    ;; do something clever, but not succeeding."
    (define (view-search-no-match-lines times regexp)
      "Search for the TIMESth occurrence of a line with no match for REGEXP.
If such a line is found, return non-nil and set the match data to that line.
If TIMES is negative, search backwards."
      ;; GNU Emacs's `view-search-no-match-lines` (`view.el:930`).
      ;;--------------------------------------------------------------
      (let ((step (if (>= times 0)
                      1
                      (begin (set! times (- times)) -1))))
        ;; "Note that we do not check the current line."
        (let loop ()
          (when (and (> times 0) (= 0 (forward-line step)))
            ;; "(forward-line 1) returns 0 on moving within the last line."
            (if (eobp)
                (set! times -1)
                (or (re-search-forward regexp (line-end-position) #t)
                    (set! times (- times 1))))
            (loop))))
      (and (= times 0) (looking-at ".*")))

    ;; The read-only-mode seams: `read-only-mode` is simple.el's, below
    ;; this library, and its view-read-only branches call these three.
    (*view-mode-active-function* view-mode-variable)
    (*view-mode-enter-function* view-mode-enter)
    (*view-exit-and-edit-function* View-exit-and-edit)

    ;;----------------------------------------------------------------
    ;; The key bindings - GNU Emacs's `defvar-keymap` body
    ;; (`view.el:128-185`), after the commands for the reason the
    ;; library header gives. The two register keys are omitted:
    ;; register.el is not ported.
    ;;------------------------------------------------------------------
    (define (bind-view! key command)
      (define-key view-mode-map (kbd key) command))

    (bind-view! "C" View-kill-and-leave)
    (bind-view! "c" View-leave)
    (bind-view! "Q" View-quit-all)
    (bind-view! "E" View-exit-and-edit)
    (bind-view! "e" View-exit)
    (bind-view! "q" View-quit)
    (bind-view! "p" View-search-last-regexp-backward)
    (bind-view! "n" View-search-last-regexp-forward)
    (bind-view! "\\" View-search-regexp-backward)
    (bind-view! "/" View-search-regexp-forward)
    (bind-view! "r" isearch-backward)
    (bind-view! "s" isearch-forward)
    ;; `m` (`point-to-register`) and `'` (`register-to-point`) await
    ;; register.el.
    (bind-view! "x" exchange-point-and-mark)
    (bind-view! "@" View-back-to-mark)
    (bind-view! "." set-mark-command)
    (bind-view! "%" View-goto-percent)
    (bind-view! "g" View-goto-line)
    (bind-view! "=" what-line)
    (bind-view! "F" View-revert-buffer-scroll-page-forward)
    (bind-view! "y" View-scroll-line-backward)
    (bind-view! "C-j" View-scroll-line-forward)
    (bind-view! "RET" View-scroll-line-forward)
    (bind-view! "u" View-scroll-half-page-backward)
    (bind-view! "d" View-scroll-half-page-forward)
    (bind-view! "z" View-scroll-page-forward-set-page-size)
    (bind-view! "w" View-scroll-page-backward-set-page-size)
    (bind-view! "DEL" View-scroll-page-backward)
    (bind-view! "SPC" View-scroll-page-forward)
    (bind-view! "S-SPC" View-scroll-page-backward)
    (bind-view! "o" View-scroll-to-buffer-end)
    (bind-view! ">" end-of-buffer)
    (bind-view! "<" beginning-of-buffer)
    (bind-view! "-" negative-argument)
    (for-each (lambda (digit)
                (bind-view! (number->string digit) digit-argument))
              '(0 1 2 3 4 5 6 7 8 9))
    (bind-view! "H" describe-mode)
    (bind-view! "?" describe-mode)
    (bind-view! "h" describe-mode)

    ))
