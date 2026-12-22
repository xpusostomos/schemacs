(define-library (schemacs progmodes hideshow)
  ;; GNU Emacs's `lisp/progmodes/hideshow.el' ported in the file's order.
  ;; Hideshow minor mode hides and shows code and comment blocks with
  ;; overlays.  Named departures are recorded in DEPARTURES.md's
  ;; hideshow section.
  (import
    (scheme base)
    (scheme char)
    (only (guile) cadr caddr cddr caar cadddr catch throw
          syntax-case syntax quasisyntax unsyntax datum->syntax
          syntax->datum)
    (only (schemacs custom) defgroup define-custom)
    (only (schemacs faces) defface)
    (only (schemacs core icons) define-icon icon-elements icon-string)
    (only (schemacs fringe) define-fringe-bitmap)
    (only (schemacs core easy-mmode) define-minor-mode)
    (only (schemacs core byte-run)
          define-obsolete-function-alias define-obsolete-variable-alias
          make-obsolete make-obsolete-variable)
    (only (schemacs core rx) rx)
    (only (schemacs core seq) seq-find)
    (only (schemacs core easymenu) easy-menu-define)
    (only (schemacs keymap) defvar-keymap keymap-set make-sparse-keymap)
    (only (schemacs command)
          define-command current-prefix-arg uarg->integer)
    (only (schemacs subr)
          ensure-list string-trim-right ignore
          make-progress-reporter progress-reporter-update
          progress-reporter-done
          add-hook remove-hook
          buffer-local-set-state buffer-local-restore-state
          event-end posn-point run-hooks user-error)
    (only (schemacs buffer)
          current-buffer buffer-local-value set-buffer-local-value!
          local-variable-p kill-local-variable
          *case-fold-search*
          major-mode
          buffer-left-margin-width set!buffer-left-margin-width
          *change-major-mode-hook*
          remove-overlays overlays-at overlays-in
          overlay-get overlay-put overlay-start overlay-end
          make-overlay delete-overlay next-overlay-change)
    (only (schemacs editfns)
          point point-min point-max goto-char buffer-size
          buffer-substring propertize format message
          save-excursion pos-bol pos-eol
          line-beginning-position line-end-position
          forward-line bolp eolp bobp eobp)
    (only (schemacs indentc) current-column move-to-column current-indentation)
    (only (schemacs indent) back-to-indentation)
    (only (schemacs cmds) beginning-of-line end-of-line)
    (only (schemacs search)
          looking-at looking-at-p looking-back re-search-forward
          re-search-backward regexp-quote save-match-data
          match-beginning match-end match-data set-match-data)
    (only (schemacs syntax)
          syntax-ppss forward-comment skip-chars-forward
          skip-chars-backward scan-error?)
    (only (schemacs textprop)
          get-text-property get-char-property invisible-p)
    (only (schemacs simple)
          add-to-invisibility-spec remove-from-invisibility-spec
          count-lines)
    (only (schemacs newcomment) comment-start comment-end)
    (only (schemacs core lisp) forward-sexp)
    (only (schemacs keyboard) *last-nonmenu-event*)
    (only (schemacs mouse) posn-set-point mouse-set-point mouse-event-p)
    (only (schemacs frame)
          display-graphic-p selected-window window-buffer
          set-window-buffer!)
    (only (schemacs xdisp) force-mode-line-update
          register-mode-line-variable!)
    (only (schemacs jit-lock) jit-lock-register jit-lock-unregister)
    (only (schemacs fns) concat nth plist-get mapconcat)
    (only (schemacs disp-table)
          make-display-table display-table-slot glyph-char glyph-face
          *standard-display-table*)
    (only (schemacs international mule-util) truncate-string-ellipsis))

  (export
   ;; faces and icons
   hs-ellipsis hs-indicator-hide hs-indicator-show
   ;; options
   hs-hide-hook hs-show-hook
   *hs-hide-comments-when-hiding-all* *hs-hide-block-behavior*
   *hs-display-lines-hidden* hs-minor-mode-hook *hs-isearch-open*
   *hs-show-indicators* *hs-indicator-type* hs-indicator-type
   set!hs-indicator-type
   *hs-indicator-maximum-buffer-size* *hs-allow-nesting*
   *hs-set-up-overlay* *hs-cycle-filter*
   *hs-indentation-respect-end-block* hs-indentation-respect-end-block
   set!hs-indentation-respect-end-block
   ;; keymaps
   hs-prefix-map hs-minor-mode-map hs-indicators-map
   hs-add-cycle-binding hs-minor-mode-menu
   ;; variables and API
   hs-hide-all-non-comment-function hs-headline
   hs--toggle-all-state set!hs--toggle-all-state
   hs-indentation--store-vars set!hs-indentation--store-vars
   hs-special-modes-alist
   hs-block-start-regexp set!hs-block-start-regexp
   hs-block-start-mdata-select set!hs-block-start-mdata-select
   hs-block-end-regexp set!hs-block-end-regexp
   hs-c-start-regexp set!hs-c-start-regexp
   hs-forward-sexp-function set!hs-forward-sexp-function
   hs-adjust-block-beginning-function set!hs-adjust-block-beginning-function
   hs-adjust-block-end-function set!hs-adjust-block-end-function
   hs-find-block-beginning-function set!hs-find-block-beginning-function
   hs-find-next-block-function set!hs-find-next-block-function
   hs-looking-at-block-start-predicate set!hs-looking-at-block-start-predicate
   hs-inside-comment-predicate set!hs-inside-comment-predicate
   hs-treesit-things set!hs-treesit-things
   hs-forward-sexp-func set!hs-forward-sexp-func
   hs-adjust-block-beginning set!hs-adjust-block-beginning
   hs-find-block-beginning-func set!hs-find-block-beginning-func
   hs-find-next-block-func set!hs-find-next-block-func
   hs-looking-at-block-start-p-func set!hs-looking-at-block-start-p-func
   hs-life-goes-on
   ;; API functions
   hs-discard-overlays hs-overlay-at hs-hideable-region-p
   hs-hideable-block-p hs-already-hidden-p hs-block-positions
   hs-hide-comment-region hs-hide-block-at-point
   hs-get-first-block-on-line hs-get-near-block hs-hide-level-recursive
   hs--filter-function hs--discard-overlay-before-changes
   hs--get-ellipsis hs-make-overlay hs--make-indicators-overlays
   hs--add-indicators hs--refresh-indicators
   hs-isearch-show hs-isearch-show-temporary
   hs-looking-at-block-start-p--default hs-inside-comment-p
   hs-inside-comment-p--default hs--set-variable hs-grok-mode-type
   hs-forward-sexp hs-find-next-block-fn--default
   hs-find-block-beg-fn--default hs-c-like-adjust-block-beginning
   turn-off-hideshow
   ;; commands
   hs-hide-all hs-show-all hs-hide-block hs-show-block hs-hide-level
   hs-toggle-hiding hs-indicator-mouse-toggle-hiding
   hs-hide-initial-comment-block hs-cycle hs-toggle-all
   hs-indentation-mode hs-indentation-mode-hook hs-indentation-mode-variable
   hs-minor-mode
   hs-minor-mode-hook hs-minor-mode-variable hs-mouse-toggle-hiding
   hs-find-next-block
   hs-find-block-beginning)

  (begin

    (defgroup hideshow ()
      "Minor mode for hiding and showing program and comment blocks."
      :prefix "hs-"
      :group 'languages)

    ;;----------------------------------------------------------------
    ;; Faces (`hideshow.el' `;;;; Faces')
    ;;----------------------------------------------------------------
    (defface 'hs-ellipsis
      '((#t :height 0.80 :box (:line-width -1) :inherit (shadow default)))
      "Face used for hideshow ellipsis.
Note: If `selective-display' ellipsis already has a face, hideshow will
use that face for the ellipsis instead."
      ':version "31.1")

    (defface 'hs-indicator-hide
      '((#t :inherit shadow))
      "Face used in hideshow indicator to indicate a hidden block."
      ':version "31.1")

    (defface 'hs-indicator-show
      '((#t :inherit hs-indicator-hide :weight bold))
      "Face used in hideshow indicator to indicate a shown block."
      ':version "31.1")

    ;;----------------------------------------------------------------
    ;; Options (`;;;; Options')
    ;;----------------------------------------------------------------
    (define-custom hs-hide-hook '()
      "Hook called (with `run-hooks') at the end of commands to hide text.
These commands include the toggling commands (when the result is to hide
a block), `hs-hide-all', `hs-hide-block' and `hs-hide-level'."
      :type 'hook
      :version "31.1")

    (define-custom hs-show-hook '()
      "Hook called (with `run-hooks') at the end of commands to show text.
These commands include the toggling commands (when the result is to show
a block), `hs-show-all' and `hs-show-block'."
      :type 'hook
      :version "31.1")

    (define-custom *hs-hide-comments-when-hiding-all* #t
      "Whether the comments should be hidden.
If non-nil, `hs-hide-all', `hs-cycle' and `hs-hide-level' will hide
comments too."
      :type 'boolean)

    (define-custom *hs-hide-block-behavior* 'after-bol
      "How hideshow should hide a block.
If set to `after-bol', hide the innermost block to which the current
line belongs.

If set to `after-cursor', hide the block after cursor position.

This only has effect in `hs-hide-block', `hs-cycle', `hs-hide-level' and
`hs-toggle-hiding' commands."
      :type
      '(choice
        (const :tag "Hide the block after cursor" after-cursor)
        (const :tag "Hide the block after beginning of current line" after-bol))
      :version "31.1")

    (define-custom *hs-display-lines-hidden* #f
      "If non-nil, display the number of hidden lines next to the ellipsis."
      :type 'boolean
      :version "31.1")

    (define-custom *hs-isearch-open* 'code
      "What kind of hidden blocks to open when doing `isearch'.
One of the following symbols:

  code    -- open only code blocks
  comment -- open only comment blocks
  t       -- open both code and comment blocks
  nil     -- open neither code nor comment blocks

This has effect only if `search-invisible' is set to `open'."
      :type '(choice (const :tag "open only code blocks" code)
                     (const :tag "open only comment blocks" comment)
                     (const :tag "open both code and comment blocks" t)
                     (const :tag "don't open any of them" nil)))

    (define-custom *hs-show-indicators* #f
      "Whether hideshow should display block hide/show indicators.
If non-nil, hideshow will display indicators for toggling the visibility
of code blocks.

The indicators appearance are specified in `hs-indicator-type' (which see)."
      :type 'boolean
      :version "31.1")

    (define-custom *hs-indicator-type* 'fringe
      "Indicate which indicator type to use for the block indicators.

The possible values can be:

 - `fringe', display the indicators in the fringe.
 - `margin', display the indicators in the margin.
 - nil, display the indicators at end-of-line.

This only has effect if `hs-indicator-type' is non-nil."
      :type '(choice
              (const :tag "Fringes" fringe)
              (const :tag "Margins" margin)
              (const :tag "Indicator at end-of-line" nil))
      :version "31.1")

    (define (hs-indicator-type)
      ;; `hs-indicator-type' is a defcustom that `hs-minor-mode' changes
      ;; buffer-locally (on a tty it switches fringe -> margin), so the
      ;; option is the starred global and this is the buffer's read of
      ;; it (the paragraph-start pattern).
      (buffer-local-value (current-buffer) 'hs-indicator-type
                          (*hs-indicator-type*)))
    (define (set!hs-indicator-type value)
      (set-buffer-local-value! (current-buffer) 'hs-indicator-type value))

    (define-custom *hs-indicator-maximum-buffer-size* 2000000
      "Max buffer size in bytes where the indicators should be enabled.
If current buffer is larger than this variable value, the indicators
will be disabled.

If set to nil, the indicators will be activated regardless of the buffer
size."
      :type '(choice natnum (const :tag "No limit" nil))
      :version "31.1")

    (define-custom *hs-allow-nesting* #f
      "If non-nil, hiding remembers internal blocks.
This means that when the outer block is shown again,
any previously hidden internal blocks remain hidden."
      :type 'boolean
      :version "31.1")

    (define-custom *hs-set-up-overlay* ignore
      "Function called with one arg, OV, a newly initialized overlay."
      :type 'function
      :version "31.1")

    (define-custom *hs-cycle-filter* #f
      "Control where typing a \\`TAB' cycles the visibility."
      :type `(choice (const :tag "Nowhere" nil)
                     (const :tag "Everywhere on the headline" t)
                     (const :tag "At block beginning" hs-hideable-block-p)
                     (const :tag "At line beginning" bolp)
                     (const :tag "Not at line beginning"
                            ,(lambda () (not (bolp))))
                     (const :tag "At line end" eolp)
                     (function :tag "Custom filter function"))
      :version "31.1")

    (define-custom *hs-indentation-respect-end-block* #f
      "If non-nil, the end of the block will not be hidden.
This only has effect if `hs-indentation-mode' is enabled.

NOTE: For some modes, enabling this may result in hiding wrong parts of
the buffer.  If this happens, enable this only for some modes (usually
using `add-hook')."
      :type 'boolean
      :local #t
      :version "31.1")
    (define (hs-indentation-respect-end-block)
      (buffer-local-value (current-buffer) 'hs-indentation-respect-end-block
                          (*hs-indentation-respect-end-block*)))
    (define (set!hs-indentation-respect-end-block value)
      (set-buffer-local-value! (current-buffer)
                               'hs-indentation-respect-end-block value))

    ;;----------------------------------------------------------------
    ;; Icons (`;;;; Icons')
    ;;----------------------------------------------------------------
    (define-icon hs-indicator-hide nil
      `((image "outline-open.svg" "outline-open.pbm"
               :face hs-indicator-hide
               :height (0.6 . em)
               :ascent center)
        (symbol "▾" "▼" :face hs-indicator-hide)
        (text "-" :face hs-indicator-hide))
      "Icon used for hide block at point.
This is only used if `hs-indicator-type' is set to `margin' or nil."
      :version "31.1")

    (define-icon hs-indicator-show nil
      `((image "outline-close.svg" "outline-close.pbm"
               :face hs-indicator-show
               :height (0.6 . em)
               :ascent center)
        (symbol "▸" "▶" :face hs-indicator-show)
        (text "+" :face hs-indicator-show))
      "Icon used for show block at point.
This is only used if `hs-indicator-type' is set to `margin' or nil."
      :version "31.1")

    (define-fringe-bitmap 'hs-hide
      #(0 1000001 1100011 110110 11100 1000 0))
    ;; ^ Emacs's seven binary rows `#b0000000' .. `#b0000000'.  Guile
    ;; has no `#b' literal, so the decimal values are written out.
    (define-fringe-bitmap 'hs-show
      #(110000 11000 1100 110 1100 11000 110000))

    ;;----------------------------------------------------------------
    ;; Keymaps (`;;;; Keymaps')
    ;;----------------------------------------------------------------
    (defvar-keymap hs-prefix-map
      :doc "Keymap for hideshow commands."
      :prefix t
      "C-h"       'hs-hide-block
      "C-d"       'hs-hide-block
      "C-s"       'hs-show-block
      "C-M-h"     'hs-hide-all
      "C-t"       'hs-hide-all
      "C-M-s"     'hs-show-all
      "C-a"       'hs-show-all
      "C-l"       'hs-hide-level
      "C-c"       'hs-toggle-hiding
      "C-e"       'hs-toggle-hiding
      "TAB"       'hs-cycle
      "<backtab>" 'hs-toggle-all)

    (defvar-keymap hs-minor-mode-map
      :doc "Keymap for hideshow minor mode."
      "S-<mouse-2>" 'hs-toggle-hiding
      "C-c @" hs-prefix-map
      "<left-fringe> <mouse-1>" 'hs-indicator-mouse-toggle-hiding)

    (defvar-keymap hs-indicators-map
      :doc "Keymap for hideshow indicators."
      "<left-margin> <mouse-1>" 'hs-indicator-mouse-toggle-hiding
      "<mouse-1>" 'hs-toggle-hiding)

    (define (%hs-overlay-toggle-map)
      ;; The `keymap' property of a hidden block's `display' string in
      ;; Emacs is the literal `(keymap (mouse-1 . hs-toggle-hiding))'.
      ;; A keymap here is a record, so the map is made once and filled
      ;; after the command is defined at the end of the library.
      %hs-overlay-toggle-map-value)

    (define %hs-overlay-toggle-map-value (make-sparse-keymap))

    (define (hs-add-cycle-binding keymap key definition)
      "Define KEY for `hs-cycle-filter'.
KEYMAP, KEY and DEFINITION are the same arguments as the ones of
`keymap-set'."
      (keymap-set (or keymap hs-minor-mode-map) key
                  (list 'menu-item "" definition
                        ':filter (lambda (cmd)
                                   (hs--filter-function cmd)))))

    (hs-add-cycle-binding #f "TAB" 'hs-toggle-hiding)

    (easy-menu-define hs-minor-mode-menu hs-minor-mode-map
      "Menu used when hideshow minor mode is active."
      '("Hide/Show"
        #("Hide Block" hs-hide-block
          :help "Hide the code or comment block at point")
        #("Show Block" hs-show-block
          :help "Show the code or comment block at point")
        #("Hide All" hs-hide-all
          :help "Hide all the blocks in the buffer")
        #("Show All" hs-show-all
          :help "Show all the blocks in the buffer")
        #("Hide Level" hs-hide-level
          :help "Hide all block at levels below the current block")
        #("Toggle Hiding Current Block" hs-toggle-hiding
          :help "Toggle the hiding state of the current block")
        #("Toggle Hiding All Blocks" hs-toggle-all
          :help "Toggle the hiding state of all the blocks")
        "----"
        #("Hide comments when hiding all"
          (*hs-hide-comments-when-hiding-all*
           (not (*hs-hide-comments-when-hiding-all*)))
          :help "If t also hide comment blocks when doing `hs-hide-all', `hs-cycle' or `hs-hide-level'"
          :style toggle
          :selected (*hs-hide-comments-when-hiding-all*))
        ("Reveal on isearch"
         #("Code blocks" (*hs-isearch-open* 'code)
           :help "Show hidden code blocks when isearch matches inside them"
           :active #t :style radio :selected (eq (*hs-isearch-open*) 'code))
         #("Comment blocks" (*hs-isearch-open* 'comment)
           :help "Show hidden comment blocks when isearch matches inside them"
           :active #t :style radio :selected (eq (*hs-isearch-open*) 'comment))
         #("Code and Comment blocks" (*hs-isearch-open* #t)
           :help "Show both hidden code and comment blocks when isearch matches inside them"
           :active #t :style radio :selected (eq (*hs-isearch-open*) #t))
         #("None" (*hs-isearch-open* #f)
           :help "Do not show hidden code or comment blocks when isearch matches inside them"
           :active #t :style radio :selected (not (*hs-isearch-open*))))))

    ;;----------------------------------------------------------------
    ;; Internal variables (`;;;; Internal variables')
    ;;----------------------------------------------------------------
    (define-syntax define-hs-local
      ;; The tree's `defvar-local': NAME's buffer-local value over
      ;; DEFAULT, with a `set!NAME' writer.
      (lambda (stx)
        (syntax-case stx ()
          ((_ name default)
           (let* ((n (syntax->datum #'name))
                  (setter (datum->syntax
                           stx
                           (string->symbol
                            (string-append "set!" (symbol->string n)))))
                  (key (datum->syntax stx (list 'quote n))))
             (quasisyntax
              (begin
                (define (#,(syntax name))
                  (buffer-local-value (current-buffer) #,key #,(syntax default)))
                (define (#,setter value)
                  (set-buffer-local-value! (current-buffer) #,key value)))))))))

    (define-hs-local hs-hide-all-non-comment-function #f)
    ;; ^ `defvar`, but a user may `setq-local` it (the commentary's
    ;; example does), so the accessor pair over a buffer slot is used.
    (define hs-headline #f)
    ;; ^ `(defvar hs-headline nil)` - a global variable, deliberately
    ;; not buffer-local in Emacs.
    (register-mode-line-variable! 'hs-headline (lambda () hs-headline))

    (define-hs-local hs--toggle-all-state #f)
    (define-hs-local hs-indentation--store-vars #f)

    ;;----------------------------------------------------------------
    ;; API variables (`;;;; API variables')
    ;;----------------------------------------------------------------
    (define hs-special-modes-alist #f)
    (set! hs-special-modes-alist hs-special-modes-alist)
    (make-obsolete-variable
     'hs-special-modes-alist
     "use the buffer-local variables instead" "31.1")

    (define-hs-local hs-block-start-regexp "\\s(")
    (define-hs-local hs-block-start-mdata-select 0)
    (define-hs-local hs-block-end-regexp "\\s)")
    (define-hs-local hs-c-start-regexp #f)
    (define-hs-local hs-forward-sexp-function forward-sexp)
    (define-hs-local hs-adjust-block-beginning-function #f)
    (define-hs-local hs-adjust-block-end-function #f)
    (define-hs-local hs-find-block-beginning-function hs-find-block-beg-fn--default)
    (define-hs-local hs-find-next-block-function hs-find-next-block-fn--default)
    (define-hs-local hs-looking-at-block-start-predicate hs-looking-at-block-start-p--default)
    (define-hs-local hs-inside-comment-predicate hs-inside-comment-p--default)
    (define-hs-local hs-treesit-things 'list)

    ;; The obsolete variable aliases (`defvar-local` variables cannot use
    ;; `define-obsolete-variable-alias` here - it shares parameter
    ;; objects - so the old names are accessor pairs over the same slot.)
    (define (hs-forward-sexp-func) (hs-forward-sexp-function))
    (define (set!hs-forward-sexp-func value) (set!hs-forward-sexp-function value))
    (make-obsolete-variable 'hs-forward-sexp-func 'hs-forward-sexp-function "31.1")
    (define (hs-adjust-block-beginning) (hs-adjust-block-beginning-function))
    (define (set!hs-adjust-block-beginning value)
      (set!hs-adjust-block-beginning-function value))
    (make-obsolete-variable 'hs-adjust-block-beginning
                            'hs-adjust-block-beginning-function "31.1")
    (define (hs-find-block-beginning-func) (hs-find-block-beginning-function))
    (define (set!hs-find-block-beginning-func value)
      (set!hs-find-block-beginning-function value))
    (make-obsolete-variable 'hs-find-block-beginning-func
                            'hs-find-block-beginning-function "31.1")
    (define (hs-find-next-block-func) (hs-find-next-block-function))
    (define (set!hs-find-next-block-func value)
      (set!hs-find-next-block-function value))
    (make-obsolete-variable 'hs-find-next-block-func
                            'hs-find-next-block-function "31.1")
    (define (hs-looking-at-block-start-p-func)
      (hs-looking-at-block-start-predicate))
    (define (set!hs-looking-at-block-start-p-func value)
      (set!hs-looking-at-block-start-predicate value))
    (make-obsolete-variable 'hs-looking-at-block-start-p-func
                            'hs-looking-at-block-start-predicate "31.1")

    ;;----------------------------------------------------------------
    ;; API functions (`;;;; API functions')
    ;;----------------------------------------------------------------
    ;; `hs-life-goes-on': evaluate BODY forms if variable `hs-minor-mode'
    ;; is non-nil.  In the dynamic context of this macro,
    ;; `case-fold-search' is t; the body is enclosed in `save-match-data'
    ;; and `save-excursion'.  Intended to be used for commands.
    (define-syntax hs-life-goes-on
      (syntax-rules ()
        ((_ body ...)
         (if (hs-minor-mode-variable)
             (parameterize ((*case-fold-search* #t))
               (save-match-data
                 (save-excursion body ...)))
             #f))))

    (define (hs-discard-overlays beg end)
      "Delete hideshow overlays in region defined by BEG and END.
Skip \"internal\" overlays if `hs-allow-nesting' is non-nil."
      (when (> beg end)
        (let ((tmp beg))
          (set! beg end)
          (set! end tmp)))
      (if (*hs-allow-nesting*)
          (let ((b beg))
            (let loop ()
              (set! b (next-overlay-change b))
              (when (> end b)
                (let ((ov (hs-overlay-at b)))
                  (when ov
                    ;; Reposition point to the end of the overlay, so we
                    ;; avoid removing the nested overlays too.
                    (set! b (overlay-end ov))
                    (delete-overlay ov)))
                (loop))))
          (remove-overlays beg end 'invisible 'hs))
      (hs--refresh-indicators beg end))

    (define (hs-overlay-at position)
      "Return hideshow overlay at POSITION, or nil if none to be found."
      (seq-find (lambda (ov) (overlay-get ov 'hs))
                (overlays-at position)))

    (define (hs-hideable-region-p beg end)
      "Return t if region between BEG and END can be hidden."
      (if (and (integer? beg) (integer? end)
               (< beg (save-excursion (goto-char end) (pos-bol))))
          #t
          #f))

    (define (hs-hideable-block-p . rest)
      "Return t if block at point is hideable.
If INCLUDE-COMMENT is non-nil, include comments first.

If there is no block at point, return nil."
      (let* ((include-comment (and (pair? rest) (car rest)))
             (positions (or (and include-comment
                                 (funcall* (hs-inside-comment-predicate)))
                            (hs-block-positions))))
        (if (and (pair? positions) (pair? (cdr positions)))
            (hs-hideable-region-p (car positions) (cadr positions))
            #f)))

    (define (funcall* f . args)
      ;; `funcall` for a slot that holds a procedure (or a command-table
      ;; symbol, through its command body).
      (apply f args))

    (define (hs-already-hidden-p)
      "Return non-nil if point is in an already-hidden block, otherwise nil."
      (save-excursion
        ;; Reposition point if it is inside a comment, and if that comment
        ;; is hideable
        (let ((c-reg (funcall* (hs-inside-comment-predicate))))
          (when c-reg (goto-char (car c-reg))))
        ;; Search for a hidden block at EOL ...
        (let ((v (or (get-char-property (pos-eol) 'invisible)
                     ;; ... or behind the current cursor position
                     (get-char-property (if (bobp) (point) (- (point) 1))
                                        'invisible))))
          (eq? v 'hs))))

    (define (hs-block-positions . rest)
      "Return the current code block positions.
This returns a list with the current code block beginning and end
positions.  This does nothing if there is not a code block at current
point."
      (let ((adjust-beg (and (pair? rest) (car rest)))
            (adjust-end (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (catch 'hs--block-exit
          (lambda ()
            (save-match-data
              (save-excursion
                (if (funcall* (hs-looking-at-block-start-predicate))
                    (let ((beg (match-end 0)) (end #f))
                      ;; `beg' is the point at the block beginning, which
                      ;; may need to be adjusted
                      (when adjust-beg
                        (set! beg
                              (if (hs-adjust-block-beginning-function)
                                  (funcall* (hs-adjust-block-beginning-function)
                                            beg)
                                  (pos-eol))))
                      (goto-char (match-beginning (hs-block-start-mdata-select)))
                      (guard (e ((scan-error? e) (throw 'hs--block-exit #f)))
                        (funcall* (hs-forward-sexp-function) 1))
                      ;; `end' is the point at the end of the block
                      (set! end
                            (cond
                             ((not adjust-end) (point))
                             ((and (string? (hs-block-end-regexp))
                                   (looking-back (hs-block-end-regexp) #f))
                              (match-beginning 0))
                             ((procedure? (hs-block-end-regexp))
                              (funcall* (hs-block-end-regexp))
                              (match-beginning 0))
                             (else (point))))
                      ;; adjust block end (if needed)
                      (when (and adjust-end
                                 (hs-adjust-block-end-function))
                        (set! end (or (funcall* (hs-adjust-block-end-function)
                                                beg)
                                      end)))
                      (list beg end))
                    #f))))
          (lambda (key . args) (car args)))))

    (define (hs-hide-comment-region beg end . rest)
      "Hide a region from BEG to END, marking it as a comment.
Optional arg REPOS-END means reposition at end."
      (hs-hide-block-at-point (list beg end)))
    (make-obsolete 'hs-hide-comment-region
                   "Use `hs-hide-block-at-point' instead." "31.1")

    (define (hs-hide-block-at-point . rest)
      "Hide block if on block beginning.
Optional arg COMMENT-REG is a list of the form (BEGIN END) and
specifies the limits of the comment, or nil if the block is not
a comment.

If hiding the block is successful, return non-nil.
Otherwise, return nil."
      (let* ((comment-reg (and (pair? rest) (car rest)))
             (block (or comment-reg (hs-block-positions #t #t))))
        (if (and (pair? block) (pair? (cdr block)))
            (let* ((beg (if comment-reg
                            (save-excursion (goto-char (car block)) (pos-eol))
                            (car block)))
                   (end (cadr block)))
              (if (hs-hideable-region-p beg end)
                  (begin
                    (cond
                     (comment-reg
                      (parameterize ((*hs-allow-nesting* #f))
                        (hs-discard-overlays beg end)))
                     ((and (*hs-allow-nesting*) (hs-overlay-at beg))
                      (delete-overlay (hs-overlay-at beg)))
                     ((not (*hs-allow-nesting*))
                      (hs-discard-overlays beg end)))
                    (goto-char end)
                    (hs-make-overlay beg end (if comment-reg 'comment 'code)))
                  (begin
                    (when comment-reg (goto-char end))
                    #f)))
            #f)))

    (define (hs-get-first-block-on-line . rest)
      "Reposition point to the first valid block found on the current line.
This searches for a valid block from current point to the end of current
line and returns the start position of the first block found.
Otherwise, if no block is found, it returns nil."
      (let* ((include-comments (and (pair? rest) (car rest)))
             (bk-point (point))
             (regexp (if include-comments
                         (concat "\\(" (hs-block-start-regexp) "\\)"
                                 "\\|\\(" (hs-c-start-regexp) "\\)")
                         (hs-block-start-regexp)))
             (exit #f))
        (let loop ()
          (when (and (not exit)
                     (funcall* (hs-find-next-block-function)
                               regexp (pos-eol) include-comments)
                     (save-excursion
                       (goto-char (match-beginning 0))
                       (if (hs-hideable-block-p include-comments)
                           (begin (set! exit (point)) #f)
                           #t)))
            (loop)))
        (unless exit (goto-char bk-point))
        exit))

    (define (hs-get-near-block . rest)
      "Reposition point to a near block around point.
It search for a valid block before and after point and return t if one
is found.

If INCLUDE-COMMENT is non-nil, it also searches for a comment block,
returning `comment' if one is found.

Intended to be used in commands."
      (let* ((include-comment (and (pair? rest) (car rest)))
             (c-reg (and include-comment
                         (funcall* (hs-inside-comment-predicate))))
             (pos #f))
        (cond
         ((and c-reg
               (hs-hideable-region-p (car c-reg) (cadr c-reg)))
          (goto-char (car c-reg))
          'comment)
         ((and (eq? (*hs-hide-block-behavior*) 'after-bol)
               (save-excursion
                 (forward-line 0)
                 (set! pos (hs-get-first-block-on-line))
                 pos))
          (goto-char pos)
          #t)
         ((or (hs-hideable-block-p)
              (and (funcall* (hs-find-block-beginning-function))
                   (hs-hideable-block-p)))
          #t)
         (else #f))))

    (define (hs-hide-level-recursive arg beg end . rest)
      "Recursively hide blocks between BEG and END that are ARG levels below point.
If INCLUDE-COMMENTS is non-nil, also hide recursive comment blocks.  If
FUNC is non-nil, call this function to hide the block instead.  If
PROGRESS is non-nil, also update a progress object, intended for
commands."
      (let ((include-comments (and (pair? rest) (car rest)))
            (func (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (progress (and (pair? rest) (pair? (cdr rest))
                           (pair? (cddr rest)) (caddr rest))))
        ;; Show all blocks in that region
        (unless (*hs-allow-nesting*) (hs-discard-overlays beg end))
        (goto-char beg)
        (let loop ()
          (when (not (>= (point) end))
            ;; Skip invisible lines
            (unless (invisible-p (point))
              (let ((b-start (hs-get-first-block-on-line include-comments)))
                (when b-start
                  (goto-char b-start)
                  (let ((comment (and include-comments
                                      (funcall* (hs-inside-comment-predicate))))
                        (code (hs-block-positions)))
                    ;; Find a block recursively according to ARG.
                    (if (> arg 1)
                        ;; Nested comment blocks in a comment block are
                        ;; impossible, so skip them.
                        (if comment
                            (goto-char (cadr comment))
                            (if (and (pair? code) (pair? (cdr code)))
                                (hs-hide-level-recursive
                                 (- arg 1) (car code) (cadr code)
                                 include-comments)))
                        ;; Now hide the block we found.
                        (begin
                          (if func
                              (funcall* func)
                              (hs-hide-block-at-point comment))
                          (when progress
                            (progress-reporter-update progress (point)))))))))
            (forward-line 1)
            (loop)))
        (goto-char end)))

    ;;----------------------------------------------------------------
    ;; Internal functions (`;;;; Internal functions')
    ;;----------------------------------------------------------------
    (define (hs--filter-function cmd)
      "Function used for `hs-cycle-filter' and `hs-add-cycle-binding'."
      (if (and (*hs-cycle-filter*)
               ;; On the headline with hideable blocks
               (save-excursion
                 (forward-line 0)
                 (hs-get-first-block-on-line))
               (or (not (procedure? (*hs-cycle-filter*)))
                   (funcall* (*hs-cycle-filter*))))
          cmd
          #f))

    (define (hs--discard-overlay-before-changes o . rest)
      "Remove overlay O before changes.
Intended to be used in `modification-hooks', `insert-in-front-hooks' and
`insert-behind-hooks'."
      (let ((beg (overlay-start o))
            (end (overlay-end o)))
        (delete-overlay o)
        (hs--refresh-indicators beg end)))

    (define (hs--get-ellipsis b e)
      "Helper function for `hs-make-overlay'.
This returns the ellipsis string to use and its face."
      (let* ((sdt (or (*standard-display-table*) (make-display-table)))
             (d-t-ellipsis
              (display-table-slot sdt 'selective-display))
             ;; Convert ellipsis vector to a propertized string
             (ellipsis
              (and (vector? d-t-ellipsis)
                   (not (= (vector-length d-t-ellipsis) 0))
                   (mapconcat
                    (lambda (g)
                      (let* ((code (glyph-char g))
                             (ch (if (char? code) code (integer->char code)))
                             (face (glyph-face g)))
                        (if face
                            (propertize (string ch) 'face face)
                            (string ch))))
                    (vector->list d-t-ellipsis)
                    "")))
             (ellipsis-face (and ellipsis
                                 (get-text-property 0 'face ellipsis)))
             (apply-face (lambda (str)
                           (if ellipsis-face
                               (propertize str 'face ellipsis-face)
                               str)))
             (lines
              (let* ((hidden (*hs-display-lines-hidden*))
                     (l (and hidden (count-lines b e)))
                     (l-1 (and l (- l 1))))
                (and hidden l
                     (let* ((l-str (format "%d %s" l-1
                                           (if (= l-1 1) "line" "lines"))))
                       (apply-face l-str)))))
             (tty-strings (and (*hs-display-lines-hidden*)
                               (not (display-graphic-p))))
             (string
              (concat (and tty-strings (apply-face "["))
                      lines
                      (or ellipsis (truncate-string-ellipsis))
                      (and tty-strings (apply-face "]")))))
        (if ellipsis-face
            ;; Return ELLIPSIS and LINES if ELLIPSIS has no face
            string
            ;; Otherwise propertize both with `hs-ellipsis'
            (propertize string 'face 'hs-ellipsis))))

    (define (hs-make-overlay b e kind)
      "Return a new overlay in region defined by B and E with type KIND.
KIND is either `code' or `comment'."
      (let* ((ov (make-overlay b e))
             (io (if (eq? 'block (*hs-isearch-open*))
                     ;; backward compatibility -- `block'<=>`code'
                     'code
                     (*hs-isearch-open*))))
        (overlay-put ov 'invisible 'hs)
        (overlay-put ov 'display
                     (propertize
                      (hs--get-ellipsis b e)
                      'mouse-face 'highlight
                      'help-echo "mouse-1: show hidden lines"
                      'keymap (%hs-overlay-toggle-map)))
        ;; Internal properties
        (overlay-put ov 'hs kind)
        ;; Isearch integration
        (when (or (eq? io #t) (eq? io kind))
          (overlay-put ov 'isearch-open-invisible hs-isearch-show)
          (overlay-put ov 'isearch-open-invisible-temporary
                       hs-isearch-show-temporary))
        ;; Remove overlay after modifications
        (overlay-put ov 'modification-hooks
                     (list hs--discard-overlay-before-changes))
        (overlay-put ov 'insert-in-front-hooks
                     (list hs--discard-overlay-before-changes))
        (overlay-put ov 'insert-behind-hooks
                     (list hs--discard-overlay-before-changes))

        (when (*hs-set-up-overlay*)
          (funcall* (*hs-set-up-overlay*) ov))
        (hs--refresh-indicators b (+ b 1))
        ov))

    (define (hs--make-indicators-overlays beg)
      "Helper function to make the indicators overlays."
      (let ((hiddenp (eq? 'hs (get-char-property (pos-eol) 'invisible)))
            (itype (hs-indicator-type)))
        ;; If we are going to use the EOL indicators, then
        ;; ignore the invisible lines which mostly are already
        ;; hidden blocks.
        (when (or itype (not hiddenp))
          (let* ((start (if itype beg (pos-eol)))
                 (o (make-overlay start (+ 1 start)))
                 (fringe-type (if hiddenp 'hs-show 'hs-hide))
                 (face-or-icon (if hiddenp 'hs-indicator-show 'hs-indicator-hide)))
            (overlay-put o 'hs-indicator #t)
            (overlay-put o 'hs-indicator-block-start beg)
            (overlay-put o 'evaporate #t)
            (overlay-put o 'priority -50)
            (overlay-put
             o 'before-string
             (cond
              ;; Fringes
              ((eq? itype 'fringe)
               (propertize
                "+" 'display
                (list 'left-fringe fringe-type face-or-icon)))
              ;; Margins
              ((eq? itype 'margin)
               (let* ((icon-elements (icon-elements face-or-icon)))
                 (propertize
                  "+" 'display
                  (list (list 'margin 'left-margin)
                        (or (plist-get icon-elements 'image)
                            (propertize (plist-get icon-elements 'string)
                                        'face (list face-or-icon 'margin)
                                        'keymap hs-indicators-map)))
                  'face (list face-or-icon 'margin)
                  'keymap hs-indicators-map)))
              ;; EOL string
              (else
               (concat
                (propertize " " 'cursor #t)
                (propertize
                 (icon-string face-or-icon)
                 'mouse-face 'highlight
                 'keymap hs-indicators-map)))))))))

    (define (hs--add-indicators . rest)
      "Add hideable indicators from BEG to END."
      (let* ((beg (or (and (pair? rest) (car rest)) (point-min)))
             (end (or (and (pair? rest) (pair? (cdr rest)) (cadr rest))
                      (point-max))))
        (goto-char beg)
        (set! beg (pos-bol))
        (goto-char end)
        ;; Include the EOL indicator positions
        (set! end (min (+ 1 (pos-eol)) (point-max)))
        (goto-char beg)
        (remove-overlays beg end 'hs-indicator #t)
        (let loop ()
          (when (not (>= (point) end))
            ;; Skip invisible lines
            (unless (invisible-p (point))
              (let ((b-beg (hs-get-first-block-on-line)))
                (when b-beg
                  (hs--make-indicators-overlays b-beg))))
            ;; Only 1 indicator per line
            (forward-line 1)
            (loop)))
        (cons 'jit-lock-bounds (cons beg end))))

    (define (hs--refresh-indicators from to)
      "Update indicator appearance in FROM and TO."
      (if (and (*hs-show-indicators*) (hs-minor-mode-variable))
          (save-match-data
            (save-excursion
              (hs--add-indicators from to)))
          #f))

    (define (hs-isearch-show ov)
      "Delete overlay OV, and set `hs-headline' to nil.

This function is meant to be used as the `isearch-open-invisible'
property of an overlay."
      (set! hs-headline #f)
      (delete-overlay ov))

    (define (hs-isearch-show-temporary ov hide-p)
      "Hide or show overlay OV, and set `hs-headline', all depending on HIDE-P.
If HIDE-P is non-nil, `hs-headline' is set to nil and overlay OV is hidden.
Otherwise, `hs-headline' is set to the line of text at the head of OV, and
OV is shown.

This function is meant to be used as the `isearch-open-invisible-temporary'
property of an overlay."
      (set! hs-headline
            (if hide-p
                #f
                (or hs-headline
                    (let ((start (overlay-start ov)))
                      (buffer-substring
                       (save-excursion (goto-char start)
                                       (beginning-of-line)
                                       (skip-chars-forward " \t")
                                       (point))
                       start)))))
      (force-mode-line-update)
      ;; handle `display' property specially
      (let ((value #f))
        (if hide-p
            (begin
              (set! value (overlay-get ov 'hs-isearch-display))
              (when value
                (overlay-put ov 'display value)
                (overlay-put ov 'hs-isearch-display #f)))
            (begin
              (set! value (overlay-get ov 'display))
              (when value
                (overlay-put ov 'display #f)
                (overlay-put ov 'hs-isearch-display value))))
        (overlay-put ov 'invisible (if hide-p 'hs #f))))

    (define (hs-looking-at-block-start-p--default)
      "Return non-nil if point is at the block start."
      (and (looking-at (hs-block-start-regexp))
           (save-match-data (not (nth 8 (syntax-ppss))))))

    (define (hs-inside-comment-p)
      (funcall* (hs-inside-comment-predicate)))
    (make-obsolete 'hs-inside-comment-p
                   "Call `hs-inside-comment-predicate' instead." "31.1")

    (define (hs-inside-comment-p--default)
      (save-excursion
        ;; the idea is to look backwards for a comment start regexp, do a
        ;; forward comment, and see if we are inside, then extend
        ;; forward and backward as long as we have comments
        (let ((amount (buffer-size))
              (rx (concat "^[[:blank:]]*\\(" (or (hs-c-start-regexp) "") "\\)"))
              (beg #f) (end #f))
          (let ((found
                 (or
                  (and (skip-chars-forward "[:blank:]")
                       (looking-at-p (hs-c-start-regexp))
                       ;; Check if there are not whitespaces before the comment
                       (if (save-excursion
                             (forward-line 0) (not (looking-at-p rx)))
                           (begin (set! amount 1) #t)
                           #t))
                  (and (re-search-backward rx (pos-bol) #t)
                       (goto-char (match-beginning 1))))))
            (if found
                (begin
                  (set! beg
                        (if (= amount 1)
                            (pos-eol)
                            (begin
                              (forward-comment (- amount))
                              (skip-chars-forward " \t\n\f")
                              (unless (save-excursion
                                        (forward-line 0) (looking-at-p rx))
                                (forward-comment 1)
                                (skip-chars-forward " \t\n\f"))
                              (pos-eol))))
                  (set! end (begin (forward-comment amount)
                                   (skip-chars-backward " \t\n\f")
                                   (point)))
                  (list beg end))
                #f)))))

    (define (hs--set-variable var nth . rest)
      "Set Hideshow VAR if already not set.
This function is meant to be used for backward compatibility with
`hs-special-modes-alist'.

NTH must be a number indicating NTH element of
`hs-special-modes-alist' or a function.

DEFAULT is a value to use as fallback."
      (let ((default (and (pair? rest) (car rest))))
        (unless (local-variable-p var) ; Already set, nothing to do.
          (let* ((old-lookup (and hs-special-modes-alist
                                  (assoc (major-mode) hs-special-modes-alist)))
                 (val (and old-lookup
                           (if (integer? nth)
                               (nth nth old-lookup)
                               (funcall* nth old-lookup)))))
            (if val
                (set-buffer-local-value! (current-buffer) var val)
                (when default
                  (set-buffer-local-value! (current-buffer) var default)))))))

    (define (hs-grok-mode-type)
      "Set up hideshow variables for new buffers.
If `hs-special-modes-alist' has information associated with the current
buffer's major mode, use that.  Otherwise, guess start, end and
`comment-start' regexps; `forward-sexp' function; and
adjust-block-beginning function."
      (hs--set-variable 'hs-block-start-regexp
                        (lambda (v) (car (ensure-list (nth 1 v)))))
      (hs--set-variable 'hs-block-start-mdata-select
                        (lambda (v) (cadr (ensure-list (nth 1 v)))))
      (hs--set-variable 'hs-block-end-regexp 2)
      (hs--set-variable 'hs-c-start-regexp 3
                        (string-trim-right
                         (regexp-quote (or (comment-start) ""))))
      (hs--set-variable 'hs-forward-sexp-function 4)
      (hs--set-variable 'hs-adjust-block-beginning-function 5)
      (hs--set-variable 'hs-find-block-beginning-function 6)
      (hs--set-variable 'hs-find-next-block-function 7)
      (hs--set-variable 'hs-looking-at-block-start-predicate 8))

    (define (hs-forward-sexp match-data-arg arg)
      "Adjust point based on MATCH-DATA and call `hs-forward-sexp-function' with ARG.
Original match data is restored upon return."
      (save-match-data
        (set-match-data match-data-arg)
        (goto-char (match-beginning (hs-block-start-mdata-select)))
        (funcall* (hs-forward-sexp-function) 1)))
    (make-obsolete 'hs-forward-sexp "Use `hs-block-positions' instead." "31.1")

    (define (hs-find-next-block-fn--default regexp bound comments)
      "Reposition point at next block-start.
Skip comments if COMMENTS is nil, and search for REGEXP in
region (point BOUND)."
      (when (not comments)
        (forward-comment (point-max)))
      (and (< (point) bound)
           (re-search-forward regexp bound #t)))

    (define (hs-find-block-beg-fn--default)
      "Reposition point at block-start.
Return point, or nil if original point was not in a block."
      (let ((here (point)) (done #f))
        ;; look if current line is block start
        (if (hs-hideable-block-p)
            here
            ;; look backward for the start of a block that contains the cursor
            (save-excursion
              (let loop ()
                (when (and (re-search-backward (hs-block-start-regexp) #f #t)
                           (goto-char (match-beginning 0))
                           ;; go again if in a comment or a string
                           (or (save-match-data (nth 8 (syntax-ppss)))
                               (not
                                (let ((pos (hs-block-positions)))
                                  (let ((end (and (pair? pos) (pair? (cdr pos))
                                                  (cadr pos))))
                                    (set! done (and end (<= here end) (point)))
                                    done)))))
                  (loop)))))
        (when done (goto-char done))
        done))
    (define-obsolete-function-alias hs-find-next-block
      hs-find-next-block-fn--default "31.1")
    (define-obsolete-function-alias hs-find-block-beginning
      hs-find-block-beg-fn--default "31.1")

    (define (hs-c-like-adjust-block-beginning initial)
      "Adjust INITIAL, the buffer position after `hs-block-start-regexp'."
      (save-excursion
        (goto-char (- initial 1))
        (forward-comment (- (buffer-size)))
        (point)))
    (make-obsolete 'hs-c-like-adjust-block-beginning
                   "Use `hs-adjust-block-beginning-function' instead." "31.1")

    (define-command (turn-off-hideshow)
      "Unconditionally turn off `hs-minor-mode'."
      (interactive '())
      (hs-minor-mode -1))

    ;;----------------------------------------------------------------
    ;; Commands (`;;;; Commands')
    ;;----------------------------------------------------------------
    (define-command (hs-hide-all)
      "Hide all top level blocks.
This command runs `hs-hide-hook'.
If `hs-hide-comments-when-hiding-all' is non-nil, also hide the
comments."
      (interactive '())
      (hs-life-goes-on
       (let ((spew (make-progress-reporter
                    "Hiding all blocks..." (point-min) (point-max))))
         (hs-hide-level-recursive
          1 (point-min) (point-max)
          (*hs-hide-comments-when-hiding-all*)
          (hs-hide-all-non-comment-function)
          spew)
         (progress-reporter-done spew))
       (run-hooks hs-hide-hook)
       #f))

    (define-command (hs-show-all)
      "Show everything then run `hs-show-hook'.  See `run-hooks'."
      (interactive '())
      (hs-life-goes-on
       (message "Showing all blocks ...")
       (parameterize ((*hs-allow-nesting* #f))
         (hs-discard-overlays (point-min) (point-max)))
       (message "Showing all blocks ... done")
       (run-hooks hs-show-hook)
       #f))

    (define-command (hs-hide-block)
      "Select a block and hide it.
This command runs `hs-hide-hook'."
      (interactive '())
      (hs-life-goes-on
       (let ((c-reg (funcall* (hs-inside-comment-predicate))))
         (cond
          ((and c-reg
                (not (hs-hideable-region-p (car c-reg) (cadr c-reg))))
           (user-error "(not enough comment lines to hide)"))
          ((or c-reg (hs-get-near-block))
           (hs-hide-block-at-point c-reg)))
         (run-hooks hs-hide-hook))
       #f))

    (define-command (hs-show-block)
      "Select a block and show it.
This command runs `hs-show-hook'.  See documentation for functions
`hs-hide-block' and `run-hooks'."
      (interactive '())
      (hs-life-goes-on
       (let* ((ov (hs-overlay-at (pos-eol)))
              (ov-start (and ov (overlay-start ov)))
              (ov-end (and ov (overlay-end ov))))
         (if (and ov ov-start ov-end)
             (begin
               (hs-discard-overlays (- ov-start 1) ov-end)
               (hs--refresh-indicators ov-start ov-end))
             (let ((block (or (funcall* (hs-inside-comment-predicate))
                              (and (funcall* (hs-find-block-beginning-function))
                                   (hs-block-positions)))))
               (when (and block (pair? block) (pair? (cdr block)))
                 (hs-discard-overlays (car block) (cadr block))))))
       (run-hooks hs-show-hook)
       #f))

    (define-command (hs-hide-level arg)
      "Hide all blocks ARG levels below this block.
If point is not in a block, hide all the ARG levels blocks in the whole
buffer.

The hook `hs-hide-hook' is run; see `run-hooks'."
      (interactive "p")
      (hs-life-goes-on
       (save-excursion
         (message "Hiding blocks ...")
         (if (hs-get-near-block)
             ;; Hide block if we are looking at one.
             (let ((pos (hs-block-positions)))
               (when (and (pair? pos) (pair? (cdr pos)))
                 (hs-hide-level-recursive
                  arg (car pos) (cadr pos)
                  (*hs-hide-comments-when-hiding-all*))))
             ;; Otherwise hide all the blocks in the current buffer
             (hs-hide-level-recursive
              ;; Increment ARG by 1, avoiding it acts like `hs-hide-all'
              (+ arg 1) (point-min) (point-max)
              (*hs-hide-comments-when-hiding-all*)))
         (message "Hiding blocks ... done"))
       (run-hooks hs-hide-hook)
       #f))

    (define-command (hs-toggle-hiding . rest)
      "Toggle hiding/showing of a block.
See `hs-hide-block' and `hs-show-block'.
Argument E should be the event that triggered this action."
      (interactive (list (*last-nonmenu-event*)))
      (let ((e (and (pair? rest) (car rest))))
        (hs-life-goes-on
         (when e (posn-set-point (event-end e)))
         (if (hs-already-hidden-p)
             (hs-show-block)
             (hs-hide-block)))))

    (define-obsolete-function-alias hs-mouse-toggle-hiding
      hs-toggle-hiding "27.1")

    (define-command (hs-indicator-mouse-toggle-hiding event)
      "Toggle block hiding with indicators."
      (interactive "e")
      ;; bug#82007 `hs-life-goes-on' is not useful here because it cannot
      ;; toggle the block visibility when the point is in another buffer,
      ;; also it is redundant because hs-toggle-hiding already uses it and
      ;; the indicators are removed after hs-minor-mode is disabled.
      (save-excursion
        (when (*hs-show-indicators*)
          (when (mouse-event-p event)
            (mouse-set-point event))
          (let* ((overlays (save-excursion
                             (goto-char (posn-point (event-end event)))
                             (overlays-in (pos-bol) (pos-eol))))
                 (pos (call/cc
                       (lambda (return)
                         (for-each
                          (lambda (ov)
                            (let ((p (overlay-get ov 'hs-indicator-block-start)))
                              (when p (return p))))
                          overlays)
                         #f))))
            (when pos
              (goto-char pos)
              (hs-toggle-hiding))))))

    (define-command (hs-hide-initial-comment-block)
      "Hide the first block of comments in a file.
This can be useful if you have huge RCS logs in those comments."
      (interactive '())
      (hs-life-goes-on
       (goto-char (point-min))
       (skip-chars-forward " \t\n\f")
       (let ((c-reg (funcall* (hs-inside-comment-predicate))))
         (when c-reg
           (hs-hide-block-at-point c-reg)))))

    (define-command (hs-cycle . rest)
      "Cycle the visibility state of the current block.
This cycles the visibility of the current block between hide the parent
block, hide the nested blocks only, and show the parent and nested
blocks.

If LEVEL is specified (interactively, the prefix numeric argument), hide
only blocks which are that many levels below the level of point."
      (interactive "p")
      (let ((level (or (and (pair? rest) (car rest)) 1))) ; For non-interactive calls
        (hs-life-goes-on
         (let ((ret (hs-get-near-block #t)))
           (when ret
             (cond ((eq? ret 'comment)
                    (hs-toggle-hiding)
                    (message "Toggle visibility"))
                   ((> level 1)
                    (let* ((pos (hs-block-positions))
                           (beg (and (pair? pos) (car pos)))
                           (end (and (pair? pos) (pair? (cdr pos)) (cadr pos))))
                      (hs-hide-level-recursive
                       level beg end (*hs-hide-comments-when-hiding-all*))
                      (message "Hide %d level" level)))
                   (else
                    (parameterize ((*hs-allow-nesting* #f))
                      (let* ((block (hs-block-positions #t #t))
                             (ov (and (pair? block)
                                      (seq-find
                                       (lambda (o)
                                         (and (eq? (overlay-get o 'invisible) 'hs)))
                                       (overlays-in (car block) (cadr block))))))
                        (cond
                         ;; Hide all if there are no hidden blocks
                         ((not ov)
                          (hs-hide-block)
                          (message "Hide block and nested blocks"))
                         ;; Hide the children blocks if the parent block is hidden
                         ((and (= (overlay-start ov) (car block))
                               (= (overlay-end ov) (cadr block)))
                          (hs-hide-level-recursive
                           1 (car block) (cadr block)
                           (*hs-hide-comments-when-hiding-all*))
                          (message "Hide first nested blocks"))
                         ;; Otherwise show all in the parent block, we cannot use
                         ;; `hs-show-block' here because we already know the
                         ;; positions.
                         (ov
                          (hs-discard-overlays (car block) (cadr block))
                          (message "Show block and nested blocks")
                          (run-hooks hs-show-hook))))))))))))

    (define-command (hs-toggle-all)
      "Hide or show all the blocks in the current buffer."
      (interactive '())
      (let ((state (hs--toggle-all-state)))
        (if state
            (parameterize ((*hs-allow-nesting* #f))
              (hs-discard-overlays (point-min) (point-max)))
            (hs-hide-all))
        (set!hs--toggle-all-state (not state))))

    (define-minor-mode hs-indentation-mode
      "Toggle indentation-based hiding/showing."
      :group 'hideshow
      (if (hs-indentation-mode-variable)
          (begin
            (set!hs-indentation--store-vars
             (buffer-local-set-state
              hs-forward-sexp-function
              (lambda (_)
                (let ((size (current-indentation)) (end #f))
                  (save-match-data
                    (save-excursion
                      (forward-line 1) ; Start from next line
                      (let loop ()
                        (when (and (not (eobp))
                                   (re-search-forward (hs-block-start-regexp)
                                                      #f #t)
                                   (> (current-indentation) size))
                          (set! end (point))
                          (forward-line 1)
                          (loop))))
                    (when end (goto-char end) (end-of-line)))))
              hs-block-start-regexp (rx (0+ blank) (1+ nonl))
              hs-block-end-regexp #f
              hs-adjust-block-end-function
              ;; Adjust line to the "end of the block" (Usually this is
              ;; the next line after the position by
              ;; `hs-forward-sexp-function' with the same indentation
              ;; level as the block start)
              (if (hs-indentation-respect-end-block)
                  (lambda (beg)
                    (save-excursion
                      (when (and (not (eobp))
                                 (forward-line 1)
                                 (not (looking-at-p (rx (0+ blank) eol)))
                                 (= (current-indentation)
                                    (save-excursion
                                      (goto-char beg)
                                      (current-indentation)))
                                 (begin (back-to-indentation)
                                        (not (hs-hideable-block-p))))
                        (point))))
                  (hs-adjust-block-end-function))
              ;; Set the other variables to their default values
              hs-looking-at-block-start-predicate
              hs-looking-at-block-start-p--default
              hs-find-next-block-function hs-find-next-block-fn--default
              hs-find-block-beginning-function hs-find-block-beg-fn--default
              hs-c-start-regexp
              (string-trim-right (regexp-quote (or (comment-start) "")))))
            ;; Refresh indicators (if needed)
            (when (and (*hs-show-indicators*) (hs-minor-mode-variable))
              (hs-minor-mode -1)
              (hs-minor-mode +1)))
          (begin
            (buffer-local-restore-state (hs-indentation--store-vars))
            (when (and (*hs-show-indicators*) (hs-minor-mode-variable))
              (hs-minor-mode -1)
              (hs-minor-mode +1)))))

    (define-minor-mode hs-minor-mode
      "Minor mode to selectively hide/show code and comment blocks.

When hideshow minor mode is on, the menu bar is augmented with hideshow
commands and the hideshow commands are enabled.
The value (hs . t) is added to `buffer-invisibility-spec'.

Turning hideshow minor mode off reverts the menu bar and the
variables to default values and disables the hideshow commands.

Lastly, the normal hook `hs-minor-mode-hook' is run using `run-hooks'."
      :group 'hideshow
      :lighter " hs"
      :keymap hs-minor-mode-map
      (set! hs-headline #f)
      (cond
       ((and (hs-minor-mode-variable)
             (not (and (comment-start) (comment-end))))
        (set!hs-minor-mode-variable! #f)
        (message "%S doesn't support the Hideshow minor mode"
                 (major-mode)))
       ((hs-minor-mode-variable)
        ;; Set the old variables
        (hs-grok-mode-type)
        ;; Turn off this mode if we change major modes.
        (add-hook *change-major-mode-hook*
                  turn-off-hideshow #f #t)
        (set-buffer-local-value! (current-buffer)
                                 'line-move-ignore-invisible #t)
        (add-to-invisibility-spec (cons 'hs #t))
        ;; Add block indicators
        (when (and (*hs-show-indicators*)
                   (or (and (integer? (*hs-indicator-maximum-buffer-size*))
                            (< (buffer-size)
                               (*hs-indicator-maximum-buffer-size*)))
                       (not (*hs-indicator-maximum-buffer-size*))))
          (when (and (not (display-graphic-p))
                     (eq? (hs-indicator-type) 'fringe))
            (set!hs-indicator-type 'margin))
          (when (eq? (hs-indicator-type) 'margin)
            (set!buffer-left-margin-width
              (current-buffer)
              (+ 1 (buffer-left-margin-width (current-buffer))))
            (set-buffer-local-value! (current-buffer)
                                     'fringes-outside-margins #t)
            ;; Force display of margins
            (when (eq? (current-buffer)
                       (window-buffer (selected-window)))
              (set-window-buffer! (selected-window)
                                  (window-buffer (selected-window)))))
          (jit-lock-register hs--add-indicators)))
       (else
        (remove-from-invisibility-spec (cons 'hs #t))
        (remove-overlays #f #f 'hs-indicator #t)
        (remove-overlays #f #f 'invisible 'hs)
        (when (*hs-show-indicators*)
          (jit-lock-unregister hs--add-indicators)
          (when (and (eq? (hs-indicator-type) 'margin)
                     (< 0 (buffer-left-margin-width (current-buffer))))
            (set!buffer-left-margin-width
              (current-buffer)
              (- (buffer-left-margin-width (current-buffer)) 1))
            (kill-local-variable 'fringes-outside-margins)
            ;; Force removal of margins
            (when (eq? (current-buffer)
                       (window-buffer (selected-window)))
              (set-window-buffer! (selected-window)
                                  (window-buffer (selected-window)))))))))

    ;; The overlay's `keymap` property is filled once the command it
    ;; names exists.
    (keymap-set %hs-overlay-toggle-map-value "mouse-1" hs-toggle-hiding)

    ;; The hook `define-minor-mode' made for `hs-minor-mode'; declared as a
    ;; custom afterwards, as `winner-mode-hook` is, because the macro
    ;; defines the parameter itself and a custom declared before it would
    ;; be replaced.
    (define-custom hs-minor-mode-hook '()
      "Hook called when hideshow minor mode is activated or deactivated."
      :type 'hook
      :version "21.1")

    ))
