(define-library (schemacs net browse-url)
  ;; GNU Emacs's `lisp/net/browse-url.el' - the part Magit needs.
  ;;
  ;; Upstream is the Emacs source this tree mirrors; `browse-url' is the
  ;; function Magit's `magit-visit-thing' and `magit-browse-thing' call
  ;; with the URL at point.
  ;;
  ;; **What is carried, and what is not.** This is not the whole of
  ;; `browse-url.el': the browser-specific launchers (`browse-url-firefox',
  ;; `-chromium', `-kde', `-chrome', `-webpositive', `-text-xterm', the
  ;; macos/windows/haiku/android defaults), the eww fallback, the
  ;; `browse-url-of-*' commands, `browse-url-button-*' and the file/mailto/
  ;; man/irc handlers are not ported. What is here is the dispatch Magit
  ;; reaches - `browse-url', its option, the handler alist and the
  ;; xdg-open launcher - with every omitted piece named rather than
  ;; pretending. `browse-url-default-browser' selects xdg-open and signals
  ;; when the platform has neither a display nor `xdg-open', which is where
  ;; Emacs's list would fall through to `eww-browse-url' (not ported).
  ;;
  ;; `thing-at-point' is `thingatpt.el''s, ported.
  ;;------------------------------------------------------------

  (import (scheme base)
          (only (schemacs callproc) call-process)
          (only (schemacs custom) defgroup define-custom)
          (only (schemacs env) getenv)
          (only (schemacs files) executable-find)
          (only (schemacs minibuffer)
                read-from-minibuffer make<history>)
          (only (schemacs command)
                define-command called-interactively? current-prefix-arg)
          (only (schemacs editfns)
                buffer-substring-no-properties region-beginning region-end point)
          (only (schemacs simple) region-active-p)
          (only (schemacs search)
                string-match string-match-p replace-match)
          (only (schemacs thingatpt) thing-at-point)
          (only (schemacs mouse) mouse-set-point)
          (only (schemacs keyboard) *last-nonmenu-event*)
          (only (schemacs textprop) get-text-property)
          (only (schemacs subr) user-error replace-regexp-in-string)
          (only (schemacs core syntax-macros) dolist))

  (export browse-url browse-url-xdg-open browse-url-default-browser
          browse-url-browser-function browse-url-secondary-browser-function
          browse-url-new-window-flag browse-url-button-open
          browse-url-button-open-url
          browse-url-handlers browse-url-default-handlers
          browse-url-button-regexp browse-url-default-scheme
          browse-url-transform-alist browse-url-can-use-xdg-open
          browse-url-select-handler browse-url-url-at-point
          browse-url-interactive-arg *browse-url-url-history*)

  (begin

    (defgroup browse-url ()
      "Use a web browser to look at a URL."
      :prefix "browse-url-"
      :group 'external)

    (define *browse-url-url-history* (make<history> '()))
    ;; ^ Emacs's `browse-url-url-history` (a `defvar` in
    ;; `browse-url.el`) - a history record here, because this tree's
    ;; prompts take the record rather than the symbol. The name carries
    ;; the stars the parameter convention gives a variable that is read
    ;; by calling; it is passed *as a value* to `read-from-minibuffer`,
    ;; which is what the reader wants.

    (define-custom browse-url-new-window-flag #f
      "Non-nil means always open a new browser window with appropriate browsers.
Passing an interactive argument to \\[browse-url], or specific browser
commands reverses the effect of this variable."
      :type 'boolean
      :group 'browse-url)

    (define-custom browse-url-transform-alist '()
      "An alist mapping transformations to be applied to URLs.
This is a list of pairs of the form (REGEXP . REPLACEMENT).  A URL
matching REGEXP is replaced by REPLACEMENT before being passed to the
browser.  The replacement is done with `replace-match', so `\\&' and
the numbered groups can be used."
      :type '(repeat (cons regexp string))
      :group 'browse-url)

    (define-custom browse-url-handlers '()
      "An alist with elements of the form (REGEXP-OR-PREDICATE . HANDLER).
Each REGEXP-OR-PREDICATE is matched against the URL to be opened
in turn and the first match's HANDLER is invoked with the URL.

A HANDLER must be a function with the same arguments as
`browse-url'.

If no REGEXP-OR-PREDICATE matches, the same procedure is
performed with the value of `browse-url-default-handlers'.  If
there is also no match, the URL is opened using the value of
`browse-url-browser-function'."
      :type '(alist :key-type (choice (regexp :tag "Regexp")
                                      (function :tag "Predicate"))
                    :value-type function)
      :group 'browse-url)

    (define browse-url-default-handlers '())
    ;; ^ `browse-url.el:592`'s four entries name `browse-url--mailto`,
    ;; `browse-url--man`, `browse-url--irc` and `browse-url-emacs`, which
    ;; are not ported (the first two call `compose-mail`/`man`). The list
    ;; is carried empty so `browse-url-select-handler`'s two-level walk
    ;; keeps Emacs's shape - a package that ports a handler appends here.

    (define-custom browse-url-default-scheme "http"
      "URL scheme that `browse-url' (and related commands) will use by default.
For example, when point is on an URL fragment like \"www.example.org\",
`browse-url' will assume that this is an \"http\" URL by default (for
example, \"http://www.example.org\")."
      :type 'string
      :group 'browse-url)

    (define-custom browse-url-button-regexp
      (string-append
       "\\b\\(\\(www\\.\\|\\(s?https?\\|ftps?\\|file\\|gophers?\\|gemini\\|"
       "nntps?\\|s?news\\|telnet\\|wais\\|mailto\\|info\\):\\)"
       "\\(//[-a-z0-9_.]+:[0-9]*\\)?"
       (let ((chars "-a-z0-9_=#$@~%&*+\\/[:word:]")
             (punct "!?:;.,"))
         (string-append
          "\\(?:"
          "[" chars punct "]+" "(" "[" chars punct "]+" ")"
          "\\(?:" "[" chars punct "]+" "[" chars "]" "\\)?"
          "\\|"
          "[" chars punct "]+" "[" chars "]"
          "\\)"))
       "\\)")
      "Regular expression that matches URLs."
      :type 'regexp
      :group 'browse-url)

    (define (browse-url-url-at-point)
      ;; GNU Emacs's `browse-url-url-at-point' (`browse-url.el:695`):
      ;; "Return a URL at or before point, or nil."
      ;;--------------------------------------------------------------
      (or (thing-at-point 'url #t)
          ;; "assume that the user is pointing at something like
          ;; gnu.org/gnu."
          (let ((f (thing-at-point 'filename #t)))
            (and f
                 (if (string-match-p (browse-url-button-regexp) f)
                     f
                     (string-append (browse-url-default-scheme) "://" f))))))

    (define (browse-url-interactive-arg prompt)
      ;; GNU Emacs's `browse-url-interactive-arg' (`browse-url.el:707`):
      ;; "Read a URL from the minibuffer, prompting with PROMPT. ...
      ;; This function returns a list (URL NEW-WINDOW-FLAG) for use in
      ;; `interactive'."
      ;;
      ;; **The region default is carried and the mouse move is not.** The
      ;; C first moves point to the click when the command came from a
      ;; mouse event; a `last-nonmenu-event` position has no ported
      ;; `mouse-set-point` caller here, and Magit never invokes these
      ;; commands interactively. `transient-mark-mode` is read the way
      ;; `simple.el`'s reader does.
      ;;--------------------------------------------------------------
      (let ((default
             (or (and (region-active-p)
                      (replace-regexp-in-string
                       "[\t\r\f\n ]+" ""
                       (buffer-substring-no-properties
                        (region-beginning) (region-end))))
                 (browse-url-url-at-point))))
        (list (read-from-minibuffer prompt #f #f #f
                                    *browse-url-url-history* default)
              (let ((flag (browse-url-new-window-flag)))
                (if flag
                    (not (current-prefix-arg))
                  (current-prefix-arg))))))

    (define (browse-url-xdg-open url . ignored)
      ;; GNU Emacs's `browse-url-xdg-open' (`browse-url.el`): "Pass the
      ;; specified URL to the \"xdg-open\" command. xdg-open is a desktop
      ;; utility that calls your preferred web browser. The optional
      ;; argument IGNORED is not used."
      ;;--------------------------------------------------------------
      (call-process "xdg-open" #f 0 #f url))

    (define (browse-url-can-use-xdg-open)
      ;; `browse-url.el`'s function: "Return non-nil if the \"xdg-open\"
      ;; program can be used." Emacs assumes a graphical display plus the
      ;; program; this tree has the same two facts.
      ;;--------------------------------------------------------------
      (and (or (getenv "DISPLAY") (getenv "WAYLAND_DISPLAY"))
           (executable-find "xdg-open")))

    (define (browse-url-default-browser url . args)
      ;; GNU Emacs's `browse-url-default-browser' (`browse-url.el:...`):
      ;; "Find a suitable browser and ask it to load URL."
      ;;
      ;; The C's platform and launcher list is reduced to the one launcher
      ;; this tree carries: `system-type` is `gnu/linux`, there is no
      ;; `pgtk` browser function, and the Firefox/Chromium/KDE/Chrome/
      ;; webpositive/xterm launchers and `eww-browse-url` are not ported.
      ;; The answer is therefore `browse-url-xdg-open` when xdg-open can
      ;; be used, and a `user-error` naming the missing launchers
      ;; otherwise - Emacs would fall through to EWW, which is not here.
      ;;--------------------------------------------------------------
      (if (browse-url-can-use-xdg-open)
          (apply browse-url-xdg-open url args)
          (user-error "No suitable browser for URL %s" url)))

    (define-custom browse-url-browser-function
      browse-url-default-browser
      "Function to display the current buffer in a WWW browser.
This is used by the `browse-url-at-point', `browse-url-at-mouse', and
`browse-url-of-file' commands.

Also see `browse-url-secondary-browser-function' and
`browse-url-handlers'."
      :type 'function
      :group 'browse-url)
    ;; ^ **Declared after `browse-url-default-browser`, not before it.**
    ;; Emacs's `defcustom` holds the symbol and needs nothing defined;
    ;; this tree's standard is the procedure, so the declaration follows
    ;; its definition - a placement departure. `browse-url-at-point',
    ;; `browse-url-at-mouse' and `browse-url-of-file' are not ported.

    (define-custom browse-url-secondary-browser-function
      browse-url-default-browser
      "Function used to launch an alternative browser.

This browser is used as the secondary browser choice, typically
when a prefix argument is given to a URL-opening command in those
modes that support this (for instance `browse-url-at-point',
`goto-addr-at-point', eww or shr)."
      :type 'function
      :group 'browse-url)

    (define-command (browse-url-button-open . args)
      "Follow the link under point using `browse-url'.
If SECONDARY (the prefix if used interactively), open with the
secondary browser instead of the default one."
      (interactive (list (current-prefix-arg) (*last-nonmenu-event*)))
      (let ((secondary (and (pair? args) (car args)))
            (mouse-event (and (pair? args) (pair? (cdr args)) (cadr args))))
        (mouse-set-point mouse-event)
        (let ((url (get-text-property (point) 'browse-url-data)))
          (unless url
            (error "No URL under point"))
          (let ((browse-url-browser-function
                 (if secondary
                     (browse-url-secondary-browser-function)
                     (browse-url-browser-function))))
            (browse-url url)))))

    (define-command (browse-url-button-open-url url)
      "Open URL using `browse-url'.
If `current-prefix-arg' is non-nil, use
`browse-url-secondary-browser-function' instead."
      (interactive "sURL: ")
      (let ((browse-url-browser-function
             (if (current-prefix-arg)
                 (browse-url-secondary-browser-function)
                 (browse-url-browser-function))))
        (browse-url url)))

    (define (browse-url-select-handler url . kind-arg)
      ;; GNU Emacs's `browse-url-select-handler' (`browse-url.el:622`):
      ;; "Return a handler of suitable for browsing URL. This searches
      ;; `browse-url-handlers', and `browse-url-default-handlers' for a
      ;; matching handler. Return nil if no handler is found."
      ;;
      ;; A handler entry's key is a regexp or a predicate. KIND is not
      ;; carried: it filters by the `browse-url-browser-kind` symbol
      ;; property, and the one launcher here is external anyway.
      ;;--------------------------------------------------------------
      (let loop ((handlers (append (browse-url-handlers)
                                   browse-url-default-handlers)))
        (cond ((null? handlers) #f)
              (else
               (let ((key (car (car handlers)))
                     (handler (cdr (car handlers))))
                 (if (cond ((string? key) (string-match-p key url))
                           ((procedure? key) (key url))
                           (else #f))
                     handler
                     (loop (cdr handlers))))))))

    (define-command (browse-url . args)
      ;; GNU Emacs's `browse-url' (`browse-url.el:...`): "Open URL using
      ;; a configurable method."
      ;;
      ;; INTERACTIVE reads the URL and the new-window flag with
      ;; `browse-url-interactive-arg`. The C's `browse-url-transform-alist`
      ;; pass, its `url-handler-mode` arm (that package is not ported) and
      ;; its display-specific `DISPLAY` environment dance are not carried.
      ;;
      ;; **A rest parameter**, where Emacs has `(url &rest args)`: this
      ;; tree's `define-command` spells a command with both a required
      ;; and a rest argument as one rest parameter (the `-command` macro
      ;; has no `a . rest` pattern).
      ;;--------------------------------------------------------------
      (interactive (browse-url-interactive-arg "URL: "))
      (let ((url (car args))
            (args (if (called-interactively? browse-url)
                      (cdr args)
                      (if (pair? (cdr args))
                          (cdr args)
                          (list (browse-url-new-window-flag))))))
        (dolist (trans (browse-url-transform-alist))
          (when (string-match (car trans) url)
            (set! url (replace-match (cdr trans) #f #t url))))
        (let ((function (or (browse-url-select-handler url)
                            (browse-url-browser-function))))
          (if (procedure? function)
              (apply function url args)
              (error "No suitable browser for URL %s" url)))))))
