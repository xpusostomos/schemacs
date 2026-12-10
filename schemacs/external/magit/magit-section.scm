(define-library (schemacs external magit magit-section)
  ;; GNU Magit's `lisp/magit-section.el' (Magit 4.x), ported whole.
  ;;
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; "Expandable sections" - the section object, the `magit-insert-section'
  ;; machinery that creates one from buffer text, the commands that move
  ;; between and show or hide them, the region/selection rules, the
  ;; highlighting overlays, and the bookmark and imenu integrations.
  ;; Everything else Magit does is built on this file.
  ;;
  ;; **What a reader has to know before comparing it to the C.**
  ;;
  ;;   * EIEIO is `(schemacs core eieio)', a GOOPS shim that keeps the
  ;;     EIEIO spellings. A class's constructor is `(NAME ':slot value ...)'
  ;;     with the keywords *quoted*, and `defclass''s initforms are
  ;;     expressions evaluated when an instance is made.
  ;;   * `cond-let.el''s shorthand names (`and$', `when$', `if-let',
  ;;     `when-let*', ...) are import renames here, the same list the
  ;;     package's `read-symbol-shorthands' block carries.
  ;;   * llama's `##' cannot be read by Guile, so every `(## FN BODY)'
  ;;     is `(llama FN BODY)' - llama's own documented alternative name.
  ;;   * a `defvar-local' is an accessor pair over a buffer slot
  ;;     (`define-magit-local' below); a plain `defvar' is a variable.
  ;;   * a section hook is a *parameter*, and its Emacs name is a symbol;
  ;;     `magit-register-section-hook!' records the pair, so
  ;;     `magit-add-section-hook' and `magit-run-section-hook' take
  ;;     either spelling, as a caller ported from magit-mode will pass
  ;;     the symbol.
  ;;   * a `defcustom' keeps its bare Emacs name (users write it in an
  ;;     init file) and is a parameter - read by calling it.
  ;;   * in Emacs `magit-menu-common-value' and `magit-menu--desc-values'
  ;;     are each *both* a variable and (a function/generic). A Lisp-1
  ;;     cannot have both, so the *variables* are the `-cache' names and
  ;;     the function and generic keep Emacs's names. The same split
  ;;     applies to `magit-section-cache-visibility' and
  ;;     `magit-section-highlight-selection': the *options* keep their
  ;;     bare user-visible names and the *functions* of those names are
  ;;     `magit-section--cache-visibility' and
  ;;     `magit-section--highlight-selection'.
  ;;   * a `defclass' slot with no `:initform' is *unbound* on a fresh
  ;;     instance - `slot-boundp' answers nil - which this file relies on
  ;;     for `washer', `painted', `heading-selection-face' and the rest.
  ;;     The EIEIO shim tells an absent initform from `:initform #f'.
  ;;   * `isearch-range-invisible' is not ported, so
  ;;     `magit-section-any-region-invisible-p' asks
  ;;     `*isearch-range-invisible-function*'; a port of isearch's
  ;;     function installs it there.
  ;;   * `magit-section-mode''s definition is at the *end* of the
  ;;     library (a placement departure): its body refers to commands the
  ;;     file defines later, and a `define' cannot refer to a binding the
  ;;     same library has not made yet without a "possibly unbound"
  ;;     warning. The keymaps stay in the C's place - a binding is data.
  ;;
  ;; **Named gaps**, each for something this tree does not have:
  ;;
  ;;   * `magit-define-section-jumper' expands to a plain command here:
  ;;     the `transient-define-suffix' decoration (`:description',
  ;;     `:inapt-if-not', `:if') is transient.el's, which is not ported.
  ;;   * `magit-section-context-menu' is defined but not wired to a
  ;;     menu: `context-menu-functions' and the `context-menu-mode'
  ;;     machinery are not ported.
  ;;   * `magit-section-mode''s line-number block does nothing:
  ;;     `display-line-numbers-mode' is not ported (nor linum/nlinum, by
  ;;     then long obsolete).
  ;;   * `magit-thing-at-point' calls through `*thing-at-point-function*'
  ;;     because `thingatpt.el' is not ported.
  ;;   * The bookmark section is whole; `magit--make-bookmark' stores
  ;;     its `magit-bookmark-variables' by *buffer slot* (the symbols
  ;;     are this tree's accessor keys), and `magit-bookmark-name''s
  ;;     default method reads them the same way.
  ;;   * The graphical visibility indicator is not used: the renderer
  ;;     does not draw a `(left-fringe BITMAP FACE)' `display' spec (nor
  ;;     a `(margin ...)' one), so `magit-section-visibility-indicator'
  ;;     answers the ellipsis pair on every display. See DEPARTURES.
  ;;   * `magit-section-mode''s `symbol-overlay-inhibit-map' slot is set
  ;;     for a package that is not here, so nothing reads it.
  ;;   * `magit-section-monkey-patch'? None - there is no such name; the
  ;;     two `define-advice' forms (`context-menu-region',
  ;;     `isearch-clean-overlays') are carried verbatim: their targets
  ;;     are not ported, so nadvice holds the advice pending.

  (import
    (scheme base)
    (only (guile)
          catch throw cadddr cdddr datum->syntax gensym make-hash-table
          hashq-ref hashq-set! parameter? procedure-name quasisyntax syntax
          syntax->datum syntax-case unsyntax unsyntax-splicing with-syntax
          identifier? syntax-violation)
    (schemacs external llama llama)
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
    (schemacs core eieio)
    (only (schemacs core cl-macs)
          cl-defun cl-flet cl-do* cl-typecase cl-assert cl-typep)
    (only (schemacs core cl-lib) cl-pushnew)
    (only (schemacs core cl-seq) cl-find-if cl-find-if-not cl-union)
    (only (schemacs core cl-extra) cl-coerce)
    (only (schemacs core cl-print) cl-prin1-to-string cl-print-object)
    (only (schemacs core seq) seq-some seq-remove seq-keep seq-find)
    (only (schemacs bookmark)
          bookmark-get-filename bookmark-make-record-default
          bookmark-prop-get bookmark-prop-set)
    (only (schemacs core cursor-sensor) cursor-sensor-move-to-tangible)
    ;; The runtime half of `magit-define-section-jumper`'s expansion:
    ;; Emacs's macro emits `transient-define-suffix`, and the jumpers
    ;; this tree writes out by hand get the same prototype from here.
    (only (schemacs transient)
          transient--register-suffix! transient-suffix)
    (only (schemacs thingatpt) thing-at-point)
    (only (schemacs core pcase)
          pcase pcase-let pcase-let* pcase-dolist pcase-lambda)
    (only (schemacs core syntax-macros)
          dolist push pop prog1 when-e unless-e cond-e while-e incf decf)
    (only (schemacs core byte-run)
          define-obsolete-variable-alias make-obsolete-variable)
    (only (schemacs core derived) define-derived-mode derived-mode-p)
    (only (schemacs core nadvice) define-advice)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs symbol-props) put get symbol-plist)
    (only (schemacs command)
          define-command current-prefix-arg with-local-quit command-name
          command-type? command-record-of)
    (only (schemacs simple)
          *this-command* *last-command* deactivate-mark *deactivate-mark-hook*
          region-active-p special-mode filter-buffer-substring-function
          buffer-disable-undo redisplay-highlight-region-function
          redisplay-unhighlight-region-function)
    (only (schemacs buffer)
          current-buffer with-current-buffer set-buffer buffer-local-value
          set-buffer-local-value! local-variable-p
          kill-local-variable buffer-name buffer-file-name buffer-read-only?
          major-mode call-with-buffer-local
          set!buffer-read-only buffer-truncate-lines set!buffer-truncate-lines
          restore-buffer-modified-p default-directory
          *inhibit-read-only* make-overlay copy-overlay move-overlay
          delete-overlay overlays-at overlays-in overlay-start overlay-end
          overlay-buffer overlay-put overlay-get overlay-properties
          remove-overlays delete-all-overlays overlayp)
    (only (schemacs marker)
          copy-marker set-marker-insertion-type markerp marker-position)
    (only (schemacs editfns)
          point point-min point-max goto-char insert insert-and-inherit
          delete-region char-before bolp eobp bobp eolp point-marker
          save-excursion forward-line
          pos-bol pos-eol line-beginning-position
          line-end-position buffer-substring buffer-substring-no-properties
          region-beginning region-end format format-message propertize
          with-demoted-errors message)
    (only (schemacs textprop)
          get-text-property put-text-property add-text-properties
          text-property-not-all next-single-property-change
          remove-list-of-text-properties set-text-properties get-char-property
          previous-single-property-change)
    (only (schemacs intervals) *text-property-default-nonsticky*)
    (only (schemacs font-lock) set!font-lock-defaults!)
    (only (schemacs frame)
          selected-window set-window-start window-buffer window-point
          set-window-point display-graphic-p *post-command-hook*
          *pre-command-hook* recenter)
    (only (schemacs window) get-buffer-window with-selected-window)
    (only (schemacs xdisp) pos-visible-in-window-p)
    (only (schemacs subr)
          add-hook remove-hook run-hooks run-hook-with-args
          run-hook-with-args-until-success define-key-after suppress-keymap
          delq remq last ensure-list user-error intern ignore-errors
          with-silent-modifications all xor car-safe string-suffix-p)
    (only (schemacs cmds) delete-char forward-char)
    (only (schemacs fns)
          mapcar mapcan mapc nreverse nconc rassq copy-sequence
          concat mapconcat substring-no-properties %substring %length
          plist-get line-number-at-pos)
    (only (schemacs intervals) plist-member)
    (only (schemacs fns) symbol-name)
    (only (schemacs data) make-local-variable aref)
    (only (schemacs character) kbd event-basic-type)
    (only (schemacs keymap)
          keymap keymapp keymap-by-name key-description make-composed-keymap
          lookup-key map-keymap define-key *default-keymap*)
    (only (schemacs keyboard)
          *this-command-keys* where-is-internal key-binding sit-for)
    (only (schemacs mouse) mouse-set-point mouse-drag-region)
    (only (schemacs subr) posn-point event-start posn-area)
    (only (schemacs menu-bar) menu-bar-keymap menu-bar-separator)
    (only (schemacs help) help-setup-xref with-help-window help-buffer)
    (only (schemacs help-fns) describe-function-1)
    (only (schemacs help-mode) help-mode)
    (only (schemacs button) make-text-button)
    (only (schemacs faces) defface)
    (only (schemacs international mule) char-displayable-p)
    (only (schemacs core warnings) display-warning)
    (only (schemacs fringe) define-fringe-bitmap)
    (only (schemacs format-spec) format-spec)
    (only (schemacs eval) funcall)
    (only (schemacs files) abbreviate-file-name)
    (only (schemacs print) princ *standard-output*)
    (only (schemacs search)
          string-match string-match-p match-beginning match-end replace-match
          save-match-data)
    (only (schemacs isearch) search-invisible))

  (export
    ;; Hooks
    magit-section-movement-hook magit-mouse-set-point-hook
    magit-section-set-visibility-hook magit-insert-section-hook
    magit-section-mode-hook
    ;; Options
    magit-section-highlight-current magit-section-highlight-selection
    magit-section-show-child-count magit-section-cache-visibility
    magit-section-initial-visibility-alist magit-section-visibility-indicators
    magit-section-keep-region-overlay magit-section-disable-line-numbers
    magit-keep-region-overlay magit-show-long-lines-warning
    magit-region-highlight-hook
    ;; Variables and keymaps
    magit-section-preserve-visibility set!magit-section-preserve-visibility
    magit-section-pre-command-region-p
    magit-section-pre-command-section magit-section-highlight-force-update
    magit-section-highlight-overlays magit-section-selection-overlays
    magit-section-highlighted-sections magit-section-focused-sections
    magit-section-inhibit-markers set!magit-section-inhibit-markers
    magit-section-insert-in-reverse set!magit-section-insert-in-reverse
    magit--refreshing-buffer-p magit-root-section magit--context-menu-section
    magit-insert-section--current magit-insert-section--parent
    magit-insert-section--oldroot
    magit--context-menu-buffer *magit--current-section-hook*
    magit--section-type-alist magit-menu--common-value-cache %pos
    magit-menu--desc-values-cache magit--plural-append-es
    magit-section--refreshed-buffers magit-section--region-overlays
    set!magit-section--region-overlays
    magit-section-visibility-cache magit--ellipses-sections
    magit-section--opened-sections magit-disabled-section-inserters
    magit--imenu-group-types set!magit--imenu-group-types
    magit--imenu-item-types
    set!magit--imenu-item-types magit-section-heading-map
    magit-section-mode-map *thing-at-point-function*
    ;; The class and the generic functions
    magit-section <magit-section>
    magit-section-ident-value magit-menu-common-value magit-section-highlight
    magit-section-paint magit-section--refine
    magit-section-get-relative-position magit-section-goto-successor
    magit-bookmark-get-filename magit-bookmark--store-buffer-values
    magit-bookmark--get-child-value magit-bookmark-get-buffer-create
    magit-bookmark-name magit--make-bookmark magit--handle-bookmark
    ;; Core
    magit-point magit-thing-at-point magit-current-section magit-section-at
    magit-section-ident magit-section-equal magit-get-section
    magit-section-lineage
    ;; Menu
    magit-section-context-menu magit-menu-item magit--menu-position-keys
    magit-menu-position magit-menu-highlight-point-section
    magit-menu--desc-values magit-menu-format-desc
    ;; Commands
    magit-section-forward magit-section-backward magit-section-up
    magit-section-forward-sibling magit-section-backward-sibling
    magit-mouse-set-point magit-section-goto magit-section-set-window-start
    magit-define-section-jumper magit--register-section-jumper!
    magit-section-show magit-section-hide
    magit-section-toggle magit-section-toggle-children
    magit-section-show-children magit-section-show-children-1
    magit-section-hide-children magit-section-show-headings
    magit-section-show-headings-1 magit-section-cycle
    magit-section-cycle-global magit-section-hidden
    magit-section-hidden-body magit-section-invisible-p
    magit-section-content-p magit-section-show-level
    magit-section-show-level-1 magit-section-show-level-1-all
    magit-section-show-level-2 magit-section-show-level-2-all
    magit-section-show-level-3 magit-section-show-level-3-all
    magit-section-show-level-4 magit-section-show-level-4-all
    magit-mouse-toggle-section magit-describe-section-briefly
    magit-describe-section
    ;; Match
    magit-section-match magit-section-match-1 magit-section-match-2
    magit-section-value-if magit-section-case magit-section-match-assoc
    ;; Create
    magit-insert-section magit-insert-section--create
    magit-insert-section--finish magit-cancel-section magit-insert-heading
    magit-insert-section-body magit-insert-headers
    magit-section--set-section-properties magit-section-maybe-add-heading-map
    magit-section-maybe-remove-heading-map magit-insert-child-count
    magit-section--opportunistic-wash
    ;; Highlight and paint
    magit-section-pre-command-hook magit-section-post-command-hook
    magit-section-deactivate-mark magit-section-update-highlight
    magit-section-highlight-selection magit-section-highlight-range
    magit-section-selective-highlight-p magit-section-update-paint
    magit-section--opportunistic-paint
    magit-section--maybe-enable-long-lines-shortcuts
    ;; Successor
    magit-section-goto-successor--same magit-section-goto-successor--related
    magit-section-goto-successor--related-1
    ;; Region
    magit-section--delete-region-overlays magit-section--highlight-region
    magit-section--unhighlight-region
    ;; Visibility
    magit-section-cached-visibility magit-section-cache-visibility
    magit-section-maybe-cache-visibility magit-section-visibility-indicator
    magit-section-maybe-update-visibility-indicator
    magit-section-maybe-paint-visibility-ellipses
    magit-section-maybe-remove-visibility-indicator
    magit-section--open-temporarily magit-section-reveal
    ;; Utilities
    magit-section-selected-p magit-section-parent-value magit-section-siblings
    magit-focused-sections magit-region-values magit-region-sections
    magit-map-sections magit-section-position-in-heading-p
    magit-section-internal-region-p magit-wash-sequence
    magit-add-section-hook magit-disable-section-inserter magit-run-section-hook
    magit-register-section-hook! magit--overlay-at magit-face-property-all
    magit--add-face-text-property magit--propertize-face magit--put-face
    magit--bolp magit--eolp magit--bol-position magit--eol-position
    ;; Imenu
    magit--imenu-create-index magit--imenu-index-name
    magit--imenu-goto-function
    ;; Mode
    magit-section-mode magit-section--remove-text-properties
    ;; Seams
    *isearch-range-invisible-function*)

  (begin

    ;;----------------------------------------------------------------
    ;; Helpers this port needs
    ;;----------------------------------------------------------------

    (define (%pos position)
      ;; A section slot's position as a number. Section positions are
      ;; markers unless `magit-section-inhibit-markers' is set, and while
      ;; Emacs coerces a marker wherever C wants a position, Scheme
      ;; arithmetic does not: every `+', `-', `<', `=' and `1+' on a
      ;; `start'/`content'/`end' goes through here first.
      ;;--------------------------------------------------------------
      (if (markerp position) (marker-position position) position))

    (define (%keymap-value map)
      ;; The keymap a section's `keymap' slot names. Emacs stores the
      ;; *symbol* of a variable whose value is the keymap and reads it
      ;; with `symbol-value'; a Scheme binding cannot be reached from a
      ;; symbol, so the variable must have been made with the `keymap'
      ;; constructor, which registers its label - see `keymap-by-name'.
      ;;--------------------------------------------------------------
      (cond ((not map) #f)
            ((keymapp map) map)
            ((symbol? map) (or (keymap-by-name map) #f))
            (else #f)))

    (define (%magit-nonnil value)
      ;; Emacs's `!NILP`: nil is `#f` *and* `()`, and `()` is true in
      ;; Scheme. Every truth test in this file that Emacs writes as a
      ;; bare test on a slot's value goes through here.
      ;;--------------------------------------------------------------
      (not (or (not value) (null? value))))

    (define %section-hook-names (make-hash-table))
    ;; ^ hook (parameter) -> the Emacs symbol that names it. A hook is a
    ;; parameter here and a symbol in Emacs; `magit-run-section-hook` is
    ;; called with the Emacs symbol in magit-mode, and
    ;; `magit-describe-section` prints the name, so the two spellings are
    ;; mapped both ways.

    (define %section-hook-parameters (make-hash-table))
    ;; ^ The reverse mapping: the Emacs symbol -> the parameter it names.

    (define (magit-register-section-hook! name hook)
      ;; Record NAME (a symbol) as the name of HOOK (a parameter), and
      ;; answer NAME.
      ;;--------------------------------------------------------------
      (hashq-set! %section-hook-names hook name)
      (hashq-set! %section-hook-parameters name hook)
      name)

    (define (%hook-parameter hook)
      ;; The parameter HOOK names: itself, or the parameter registered
      ;; under the symbol. Answers #f when a symbol names no hook.
      ;;--------------------------------------------------------------
      (cond ((parameter? hook) hook)
            ((symbol? hook) (hashq-ref %section-hook-parameters hook #f))
            (else #f)))

    (define (%section-hook-name hook)
      ;; The Emacs symbol that names HOOK, for display.
      ;;--------------------------------------------------------------
      (cond ((symbol? hook) hook)
            ((parameter? hook)
             (or (hashq-ref %section-hook-names hook #f) 'magit-section-hook))
            (else 'magit-section-hook)))

    (define (%function-name function)
      ;; The name of FUNCTION for display: a symbol as it stands (Emacs
      ;; stores symbols in the `inserter' slot), a procedure's own name,
      ;; or `lambda'. `magit-describe-section` prints it with
      ;; `symbol-name`.
      ;;--------------------------------------------------------------
      (cond ((symbol? function) function)
            ((procedure? function) (or (procedure-name function) 'lambda))
            (else 'lambda)))

    (define (%keymap-set-after keymap key definition)
      ;; Emacs 29's `keymap-set-after` (`keymap.el:162`): "Add a binding
      ;; in KEYMAP for KEY.  If KEY is a string, its parsed form is
      ;; used." `define-key-after` is the tree's function of the same
      ;; shape and takes the parsed key.
      ;;--------------------------------------------------------------
      (define-key-after keymap (kbd key) definition))

    (define *thing-at-point-function* (make-parameter #f))
    ;; ^ A seam for `thingatpt.el`'s `thing-at-point'. `magit-thing-at-point`
    ;; is the only user; the end of this library installs the ported
    ;; `thing-at-point' here.

    (define-syntax define-magit-local
      ;; The tree's spelling of `defvar-local`: NAME's buffer-local value
      ;; over DEFAULT (the global fallback), with a `set!NAME` writer -
      ;; Emacs's `setq-local` and `setq` at a buffer whose slot exists.
      ;;--------------------------------------------------------------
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

    ;;----------------------------------------------------------------
    ;; Hooks - `:120'
    ;;----------------------------------------------------------------

    (define magit-section-movement-hook (make-parameter '()))
    ;; ^ GNU Emacs's `magit-section-movement-hook` (`magit-section.el:122`):
    ;; "Hook run by `magit-section-goto`."

    (define magit-mouse-set-point-hook (make-parameter '()))
    ;; ^ `:127': "Hook run by `magit-mouse-set-point-hook`."

    (define magit-section-set-visibility-hook (make-parameter '()))
    ;; ^ `:130': "Hook used to set the initial visibility of a section.
    ;; Stop at the first function that returns non-nil. The returned
    ;; value should be `show`, `hide` or nil." **The C's default is
    ;; `(list #'magit-section-cached-visibility)`; that function is
    ;; defined below, so the default is installed there** - a parameter
    ;; needs its value when it is made, where a `defvar` does not.

    (define magit-section-mode-hook (make-parameter '()))
    ;; ^ `define-derived-mode magit-section-mode`'s hook (`:483`).

    (define magit-insert-section-hook (make-parameter '()))
    ;; ^ `:1379': "Hook run after `magit-insert-section's BODY." A plain
    ;; `defvar', and a parameter because `magit-insert-headers`
    ;; `let`-binds it through `add-hook`/`remove-hook`.

    (magit-register-section-hook! 'magit-section-movement-hook
                                  magit-section-movement-hook)
    (magit-register-section-hook! 'magit-mouse-set-point-hook
                                  magit-mouse-set-point-hook)
    (magit-register-section-hook! 'magit-section-set-visibility-hook
                                  magit-section-set-visibility-hook)
    (magit-register-section-hook! 'magit-insert-section-hook
                                  magit-insert-section-hook)

    ;;----------------------------------------------------------------
    ;; Options - `:138'
    ;;----------------------------------------------------------------

    (defgroup magit-section ()
      "Expandable sections."
      :link '(info-link "(magit)Sections")
      :group 'extensions)
    ;; ^ `:140'.

    (define-custom magit-section-highlight-current #t
      "Whether to highlight the current section."
      :package-version '(magit-section . "4.3.6")
      :group 'magit-section
      :type 'boolean)
    ;; ^ `:145'.

    (define-custom magit-section-highlight-selection #t
      "Whether to highlight the selected sections.
If you disable this, you probably also want to disable
`magit-section-highlight-current' to get the region to
always look as it would be in non-magit buffers."
      :package-version '(magit-section . "4.3.6")
      :group 'magit-section
      :type 'boolean)
    ;; ^ `:151'.

    (define-custom magit-section-show-child-count #t
      "Whether to append the number of children to section headings.
This only applies to sections for which doing so makes sense."
      :package-version '(magit-section . "2.1.0")
      :group 'magit-section
      :type 'boolean)
    ;; ^ `:160'.

    (define-custom magit-section-cache-visibility #t
      "Whether to cache visibility of sections.

Sections always retain their visibility state when they are being
recreated during a refresh.  But if a section disappears and then
later reappears again, then this option controls whether this is
the case.

If t, then cache the visibility of all sections.  If a list of
section types, then only do so for matching sections.  If nil,
then don't do so for any sections."
      :package-version '(magit-section . "2.12.0")
      :group 'magit-section
      :type '(choice (const :tag "Don't cache visibility" #f)
                     (const :tag "Cache visibility of all sections" #t)
                     (repeat :tag "Cache visibility for section types" symbol)))
    ;; ^ `:167'.

    (define-custom magit-section-initial-visibility-alist
      '((stashes . hide))
      "Alist controlling the initial visibility of sections.

Each element maps a section type or lineage to the initial
visibility state for such sections.  The state has to be one of
`show' or `hide', or a function that returns one of these symbols.
A function is called with the section as the only argument.

Use the command `magit-describe-section' to determine a section's
lineage or type.  The vector in the output is the section lineage
and the type is the first element of that vector.  Wildcards can
be used, see `magit-section-match'.

Currently this option is only used to override hardcoded defaults,
but in the future it will also be used set the defaults.

An entry whose key is `magit-status-initial-section' specifies
the visibility of the section `magit-status-goto-initial-section'
jumps to.  This does not only override defaults, but also other
entries of this alist."
      :package-version '(magit-section . "2.12.0")
      :group 'magit-section
      :type '(alist :key-type (sexp :tag "Section type/lineage")
                    :value-type (choice (const hide) (const show) function)))
    ;; ^ `:184'.

    (define-custom magit-section-visibility-indicators
      (list (cons 'magit-fringe-bitmap> 'magit-fringe-bitmapv)
            (cons (if (char-displayable-p #\…) "…" "...") #t))
      "Whether and how to indicate that a section can be expanded/collapsed.

If nil, then don't show any indicators.  Otherwise the value has to
be a list with two elements.  The first controls the indicators used
in graphical frames, the second the indicators in terminal frames.
For graphical frames all of the following forms are valid, while
terminal frames do not have fringes and thus do not support the first
form.

\(EXPANDABLE-BITMAP . COLLAPSIBLE-BITMAP)

  Both values have to be variables whose values are fringe
  bitmaps.  In this case every section that can be expanded or
  collapsed gets an indicator in the left fringe.

  To provide extra padding around the indicator, set
  `left-fringe-width' in `magit-mode-hook'.

\(EXPANDABLE-CHAR . COLLAPSIBLE-CHAR)

  In this case every section that can be expanded or collapsed
  gets an indicator in the left margin.

\(STRING . BOOLEAN)

  In this case STRING (usually an ellipsis) is shown at the end
  of the heading of every collapsed section.  Expanded sections
  get no indicator.  The cdr controls whether the appearance of
  these ellipsis take section highlighting into account.  Doing
  so might potentially have an impact on performance, while not
  doing so is kinda ugly."
      :package-version '(magit-section . "3.0.0")
      :group 'magit-section
      :type '(choice
              (const :tag "No indicators" #f)
              (list (choice :tag "In graphical frames"
                            (cons :tag "Use +- fringe indicators"
                                  :format "%{%t%}%v\n"
                                  (const :format " " magit-fringe-bitmap+)
                                  (const :format " " magit-fringe-bitmap-))
                            (cons :tag "Use >v fringe indicators"
                                  :format "%{%t%}%v\n"
                                  (const :format " " magit-fringe-bitmap>)
                                  (const :format " " magit-fringe-bitmapv))
                            (cons :tag "Use bold >v fringe indicators"
                                  :format "%{%t%}%v\n"
                                  (const :format " " magit-fringe-bitmap-bold>)
                                  (const :format " " magit-fringe-bitmap-boldv))
                            (cons :tag "Use custom fringe indicators"
                                  (variable :tag "Expandable bitmap variable")
                                  (variable :tag "Collapsible bitmap variable"))
                            (cons :tag "Use margin indicators"
                                  (character :tag "Expandable char" #\+)
                                  (character :tag "Collapsible char" #\-))
                            (cons :tag "Use ellipses at end of headings"
                                  (string :tag "Ellipsis" "…")
                                  (choice :tag "Use face kludge"
                                          (const :tag "Yes (potentially slow)" #t)
                                          (const :tag "No (kinda ugly)" #f))))
                    (choice :tag "In terminal frames"
                            (cons :tag "Use margin indicators"
                                  (character :tag "Expandable char" #\+)
                                  (character :tag "Collapsible char" #\-))
                            (cons :tag "Use ellipses at end of headings"
                                  (string :tag "Ellipsis" "…")
                                  (choice :tag "Use face kludge"
                                          (const :tag "Yes (potentially slow)" #t)
                                          (const :tag "No (kinda ugly)" #f)))))))
    ;; ^ `:212'.

    (define-custom magit-section-keep-region-overlay #f
      "Whether to keep the region overlay when there is a valid selection.

We strongly suggest that you keep the default value, nil.

By default Magit removes the regular region overlay if, and only
if, that region constitutes a valid selection as understood by
Magit commands.  Otherwise it does not remove that overlay, and
the region looks like it would in other buffers.

There are two types of such valid selections: hunk-internal
regions and regions that select two or more sibling sections.
In such cases Magit removes the region overlay and instead
highlights a slightly larger range.  All text (for hunk-internal
regions) or the headings of all sections (for sibling selections)
that are inside that range (not just inside the region) are acted
on by commands such as the staging command.  This buffer range
begins at the beginning of the line on which the region begins
and ends at the end of the line on which the region ends.

Because Magit acts on this larger range and not the region, it is
actually quite important to visualize that larger range.  If we
don't do that, then one might think that these commands act on
the region instead.  If you want to *also* visualize the region,
then set this option to t.  But please note that when the region
does *not* constitute a valid selection, then the region is
*always* visualized as usual, and that it is usually under such
circumstances that you want to use a non-magit command to act on
the region.

Depending on the used theme, the `magit-*-highlight-selection'
faces might conflict with the `region' face.  If that happens and
it bothers you, then you have to customize these faces to address
the conflicts."
      :package-version '(magit-section . "2.3.0")
      :group 'magit-section
      :type 'boolean)
    ;; ^ `:284'.

    (define-custom magit-section-disable-line-numbers #t
      "In Magit buffers, whether to disable modes that display line numbers.

Some users who turn on `global-display-line-numbers-mode' (or
`global-nlinum-mode' or `global-linum-mode') expect line numbers
to be displayed everywhere except in Magit buffers.  Other users
do not expect Magit buffers to be treated differently.  At least
in theory users in the first group should not use the global mode,
but that ship has sailed, thus this option."
      :package-version '(magit-section . "3.0.0")
      :group 'magit-section
      :type 'boolean)
    ;; ^ `:322'.

    (define-obsolete-variable-alias magit-keep-region-overlay
      magit-section-keep-region-overlay "Magit-Section 4.0.0")
    ;; ^ `:113'. **Moved after the option it aliases**: the alias is a
    ;; `define` sharing the parameter object, so the current name has to
    ;; exist first (Emacs reads the value lazily, so its order works
    ;; there).

    (make-obsolete-variable 'magit-section-visibility-indicator
                            'magit-section-visibility-indicators
                            "Magit-Section 4.5.0")
    ;; ^ `:116'. In Emacs this symbol is *both* an obsolete variable and
    ;; the function defined at `:2032`; a Lisp-1 has one binding, and the
    ;; function is the live one. The marking is kept for fidelity.

    ;;----------------------------------------------------------------
    ;; Variables - `:335'
    ;;----------------------------------------------------------------

    (define-magit-local magit-section-preserve-visibility #t)
    ;; ^ `:337'.

    (define-magit-local magit-section-pre-command-region-p #f)
    (define-magit-local magit-section-pre-command-section #f)
    ;; ^ `:339'-`:340'.

    (define-magit-local magit-section-highlight-force-update #f)
    (define-magit-local magit-section-highlight-overlays '())
    (define-magit-local magit-section-selection-overlays '())
    (define-magit-local magit-section-highlighted-sections '())
    ;; ^ `:345': "List of highlighted sections that may have to be
    ;; repainted on focus change."
    (define-magit-local magit-section-focused-sections #f)
    ;; ^ `:347'.

    (define-magit-local magit-section-inhibit-markers #f)
    (define-magit-local magit-section-insert-in-reverse #f)
    ;; ^ `:349'-`:350'.

    (define-magit-local magit--refreshing-buffer-p #f)
    ;; ^ `:352': "Whether the current buffer is presently being
    ;; refreshed."

    (define-magit-local magit-root-section #f)
    ;; ^ `:532': "The root section in the current buffer. All other
    ;; sections are descendants of this section. The value of this
    ;; variable is set by `magit-insert-section' and you should never
    ;; modify it."
    (put 'magit-root-section 'permanent-local #t)

    (define-magit-local magit--context-menu-section #f)
    ;; ^ `:539': "For internal use only."

    (define magit--context-menu-buffer #f)
    ;; ^ `:541': "For internal use only." A plain `defvar` - the context
    ;; menu records the buffer the click was in, not a buffer-local.

    ;;----------------------------------------------------------------
    ;; Faces - `:355'
    ;;----------------------------------------------------------------

    (defgroup magit-section-faces ()
      "Faces used by Magit-Section."
      :group 'magit-section
      :group 'faces)
    ;; ^ `:357'.

    (defface 'magit-section-highlight
      '((((class color) (background light)) :extend #t :background "grey95")
        (((class color) (background dark)) :extend #t :background "grey20"))
      "Face for highlighting the current section."
      ':group 'magit-section-faces)
    ;; ^ `:362'.

    (defface 'magit-section-heading
      '((((class color) (background light))
         :extend #t :foreground "DarkGoldenrod4" :weight bold)
        (((class color) (background dark))
         :extend #t :foreground "LightGoldenrod2" :weight bold))
      "Face for section headings."
      ':group 'magit-section-faces)
    ;; ^ `:372'.

    (defface 'magit-section-secondary-heading
      '((#t :extend #t :weight bold))
      "Face for section headings of some secondary headings."
      ':group 'magit-section-faces)
    ;; ^ `:384'.

    (defface 'magit-section-heading-selection
      '((((class color) (background light)) :extend #t :foreground "salmon4")
        (((class color) (background dark)) :extend #t :foreground "LightSalmon3"))
      "Face for selected section headings."
      ':group 'magit-section-faces)
    ;; ^ `:389'.

    (defface 'magit-section-child-count '((#t #f))
      "Face used for child counts at the end of some section headings."
      ':group 'magit-section-faces)
    ;; ^ `:399'.

    (defface 'magit-left-margin '((#t :inherit default))
      "Face used for the left margin.

Currently this is only used for section visibility indicators, and only
when `magit-section-visibility-indicators' is configured to show them in
the margin."
      ':group 'magit-section-faces)
    ;; ^ `:403'.

    ;;----------------------------------------------------------------
    ;; Classes - `:421'
    ;;----------------------------------------------------------------

    (define *magit--current-section-hook* (make-parameter '()))
    ;; ^ `:423': "Internal variable used for `magit-describe-section`."
    ;; A parameter: `magit-run-section-hook` `let`-binds it around each
    ;; inserter, and the class's `inserter` initform reads it.

    (define magit--section-type-alist '())
    (set! magit--section-type-alist magit--section-type-alist)
    ;; ^ `:426'. `warn-variable-setq'? No: another library sets it -
    ;; magit-base does `(setf (alist-get 'commit magit--section-type-alist)
    ;; ...)` - so it must be marked mutable against the compiler's
    ;; constant folding, the tree's self-assignment rule.

    (defclass magit-section ()
      ((type     :initform #f :initarg :type)
       (keymap   :initform #f)
       (value    :initform #f)
       (start    :initform #f)
       (content  :initform #f)
       (end      :initform #f)
       (hidden)
       (painted)
       (washer   :initform #f :initarg :washer)
       (inserter :initform (*magit--current-section-hook*))
       (selective-highlight    :initform #f :initarg :selective-highlight)
       (heading-highlight-face :initform #f :initarg :heading-highlight-face)
       (heading-selection-face :initform #f :initarg :heading-selection-face)
       (parent   :initform #f)
       (children :initform '())))
    ;; ^ `:428'. The `nil` initforms are `#f` here, the tree's nil; the
    ;; `hidden` and `painted` slots have no initform in the C because
    ;; `slot-boundp` tells "never set" from "set to nil", and GOOPS has
    ;; the same unbound state. `children`'s nil is `'()` - it is a list
    ;; in every use, and `car`/`append` need a list.

    ;;----------------------------------------------------------------
    ;; Mode (the keymaps) - `:445'
    ;;----------------------------------------------------------------

    (define magit-section-heading-map (keymap '*magit-section-heading-map*))
    ;; ^ `defvar-keymap magit-section-heading-map` (`:449`): "Keymap
    ;; used in the heading line of all expandable sections. This keymap
    ;; is used in addition to the section-specific keymap, if any."
    ;;
    ;; **`<double-mouse-N>` and `<left-margin>` are bound for fidelity
    ;; but never fire**: this tree generates neither double-click nor
    ;; margin events. `<left-fringe>` does fire - `posn-at-x-y` answers
    ;; it - so the fringe click is live.
    (define-key magit-section-heading-map
      (kbd "<double-down-mouse-1>") 'ignore)
    (define-key magit-section-heading-map
      (kbd "<double-mouse-1>") 'magit-mouse-toggle-section)
    (define-key magit-section-heading-map
      (kbd "<double-mouse-2>") 'magit-mouse-toggle-section)
    (define-key magit-section-heading-map
      (kbd "<left-margin> <mouse-1>") 'magit-mouse-toggle-section)

    (define magit-section-mode-map (keymap '*magit-section-mode-map*))
    ;; ^ `defvar-keymap magit-section-mode-map` (`:457`): "Parent keymap
    ;; for keymaps of modes derived from `magit-section-mode'."
    ;;
    ;; The C's `:full t` makes a full (char-table) keymap instead of a
    ;; sparse one, which a hash-based keymap does not distinguish;
    ;; `:suppress t` is `suppress-keymap`, which is carried.
    (suppress-keymap magit-section-mode-map)
    (define-key magit-section-mode-map
      (kbd "<left-fringe> <mouse-1>") 'magit-mouse-toggle-section)
    (define-key magit-section-mode-map
      (kbd "<left-fringe> <mouse-2>") 'magit-mouse-toggle-section)
    (define-key magit-section-mode-map (kbd "TAB") 'magit-section-toggle)
    (define-key magit-section-mode-map (kbd "C-c TAB") 'magit-section-cycle)
    (define-key magit-section-mode-map (kbd "C-<tab>") 'magit-section-cycle)
    (define-key magit-section-mode-map (kbd "M-<tab>") 'magit-section-cycle)
    ;; "<backtab> is the most portable binding for Shift+Tab."
    (define-key magit-section-mode-map
      (kbd "<backtab>") 'magit-section-cycle-global)
    (define-key magit-section-mode-map (kbd "^") 'magit-section-up)
    (define-key magit-section-mode-map (kbd "p") 'magit-section-backward)
    (define-key magit-section-mode-map (kbd "n") 'magit-section-forward)
    (define-key magit-section-mode-map
      (kbd "M-p") 'magit-section-backward-sibling)
    (define-key magit-section-mode-map
      (kbd "M-n") 'magit-section-forward-sibling)
    (define-key magit-section-mode-map (kbd "1") 'magit-section-show-level-1)
    (define-key magit-section-mode-map (kbd "2") 'magit-section-show-level-2)
    (define-key magit-section-mode-map (kbd "3") 'magit-section-show-level-3)
    (define-key magit-section-mode-map (kbd "4") 'magit-section-show-level-4)
    (define-key magit-section-mode-map
      (kbd "M-1") 'magit-section-show-level-1-all)
    (define-key magit-section-mode-map
      (kbd "M-2") 'magit-section-show-level-2-all)
    (define-key magit-section-mode-map
      (kbd "M-3") 'magit-section-show-level-3-all)
    (define-key magit-section-mode-map
      (kbd "M-4") 'magit-section-show-level-4-all)

    (define-derived-mode (magit-section-mode special-mode "Magit-Sections"
                                             magit-section-mode-map
                                             magit-section-mode-hook)
      "Parent major mode from which major modes with Magit-like sections inherit.

Magit-Section is documented in info node `(magit-section)'."
      (buffer-disable-undo)
      (set!buffer-truncate-lines (current-buffer) #t)
      (set!buffer-read-only (current-buffer) #t)
      ;; "`(setq-local line-move-visual t)'; See #1771." The buffer's own
      ;; slot: `line-move` reads it before the global option.
      (set-buffer-local-value! (current-buffer) 'line-move-visual #t)
      ;; "Turn off syntactic font locking. See #5420."
      (set!font-lock-defaults! '(#f #t))
      ;; `(setq show-trailing-whitespace nil)': buffer-local, as above.
      (set-buffer-local-value! (current-buffer) 'show-trailing-whitespace #f)
      ;; `(setq-local symbol-overlay-inhibit-map t)': symbol-overlay is
      ;; not ported; the slot is set for a port of it.
      (set-buffer-local-value! (current-buffer) 'symbol-overlay-inhibit-map #t)
      (set-buffer-local-value! (current-buffer) 'list-buffers-directory
                               (abbreviate-file-name (default-directory)))
      (set-buffer-local-value!
       (current-buffer) 'text-property-default-nonsticky
       (cons (cons 'keymap #t)
             (buffer-local-value (current-buffer)
                                 'text-property-default-nonsticky
                                 (*text-property-default-nonsticky*))))
      (add-hook *pre-command-hook* magit-section-pre-command-hook #f #t)
      (add-hook *post-command-hook* magit-section-post-command-hook #t #t)
      (add-hook *deactivate-mark-hook* magit-section-deactivate-mark #t #t)
      (set-buffer-local-value! (current-buffer)
                               'redisplay-highlight-region-function
                               magit-section--highlight-region)
      (set-buffer-local-value! (current-buffer)
                               'redisplay-unhighlight-region-function
                               magit-section--unhighlight-region)
      ;; "`(add-function :filter-return (local 'filter-buffer-substring-function)
      ;;                 #'magit-section--remove-text-properties)'": the
      ;; `(local ...)' place is nadvice's named gap, so the composition
      ;; is written out - the buffer's current filter, then the strip.
      (let ((base (filter-buffer-substring-function)))
        (set-buffer-local-value!
         (current-buffer) 'filter-buffer-substring-function
         (lambda (beg end delete)
           (magit-section--remove-text-properties (base beg end delete)))))
      ;; `(when (fboundp 'magit-section-context-menu)
      ;;    (add-hook 'context-menu-functions #'magit-section-context-menu 10 t))':
      ;; context menus are not ported.
      ;;
      ;; `(when magit-section-disable-line-numbers ...)': the line-number
      ;; modes it turns off (`linum-mode', `nlinum-mode',
      ;; `display-line-numbers-mode') are not ported.
      ;;
      ;; `(when (fboundp 'magit-preserve-section-visibility-cache) ...)':
      ;; that function is magit-mode.el's, not this file's.
      )

    (define (magit-section--remove-text-properties string)
      "Remove all text-properties from STRING.
Most importantly `magit-section'."
      (set-text-properties 0 (string-length string) #f string)
      string)

    ;;----------------------------------------------------------------
    ;; Core - `:530'
    ;;----------------------------------------------------------------

    (define (magit-point)
      "Return point or the position where the context menu was invoked.
When using the context menu, return the position the user clicked
on, provided the current buffer is the buffer in which the click
occurred.  Otherwise return the same value as `point'."
      (if (magit--context-menu-section)
          (magit-menu-position)
          (point)))

    (define (magit-thing-at-point thing . no-properties-arg)
      "Return the THING at point or where the context menu was invoked.
When using the context menu, return the thing the user clicked
on, provided the current buffer is the buffer in which the click
occurred.  Otherwise return the same value as `thing-at-point'.
For the meaning of THING and NO-PROPERTIES see that function."
      (let ((no-properties (and (pair? no-properties-arg)
                                (car no-properties-arg)))
            (fn (*thing-at-point-function*)))
        (unless fn
          (error "`thing-at-point' is not ported"))
        (if-let ((pos (magit-menu-position)))
            (save-excursion
              (goto-char pos)
              (fn thing no-properties))
            (fn thing no-properties))))

    (define (magit-current-section)
      "Return the section at point or where the context menu was invoked.
When using the context menu, return the section that the user
clicked on, provided the current buffer is the buffer in which
the click occurred.  Otherwise return the section at point."
      (or (magit--context-menu-section)
          (magit-section-at)
          (magit-root-section)))

    (define (magit-section-at . position-arg)
      "Return the section at POSITION, defaulting to point."
      (let ((position (and (pair? position-arg) (car position-arg))))
        (get-text-property (or position (point)) 'magit-section)))

    (define (magit-section-ident section)
      "Return an unique identifier for SECTION.
The return value has the form ((TYPE . VALUE)...)."
      (cons (cons (oref section type)
                  (magit-section-ident-value section))
            (let ((parent (oref section parent)))
              (if parent (magit-section-ident parent) '()))))

    (define (magit-section-equal a b)
      "Return t if A an B are the same section."
      (and a b (equal? (magit-section-ident a)
                       (magit-section-ident b))))

    (cl-defgeneric magit-section-ident-value (object)
      "Return OBJECT's value, making it constant and unique if necessary.

This is used to correlate different incarnations of the same
section, see `magit-section-ident' and `magit-get-section'.

Sections whose values are not constant and/or unique should
implement a method that return a value that can be used for
thispurpose.")

    (cl-defmethod magit-section-ident-value ((section magit-section))
      "Return the value unless it is an object.

Different object incarnations representing the same value tend to
not be equal, so call this generic function on the object itself
to determine a constant value."
      (let ((value (oref section value)))
        (if (eieio-object-p value)
            (magit-section-ident-value value)
            value)))

    (cl-defmethod magit-section-ident-value ((object eieio-default-superclass))
      "For values that are objects, simply return the object itself.
Two objects that represent the same entity are not `equal'.  So if
the values of the objects of a certain section class are themselves
objects, then a method has to be defined for objects of one of the
involved classes."
      object)

    (define (magit-get-section ident . root-arg)
      "Return the section identified by IDENT.
IDENT has to be a list as returned by `magit-section-ident'.
If optional ROOT is non-nil, then search in that section tree
instead of in the one whose root `magit-root-section' is."
      (let* ((root (and (pair? root-arg) (car root-arg)))
             (section (or root (magit-root-section)))
             (ident (reverse ident)))
        (when (and (pair? ident)
                   (eq? (car (car ident)) (oref section type)))
          (let loop ((rest (cdr ident)))
            (cond
             ((null? rest) section)
             (else
              (let* ((cell (car rest))
                     (type (car cell))
                     (value (cdr cell)))
                (set! section
                      (cl-find-if
                       (lambda (s)
                         (and (eq? (oref s type) type)
                              (equal? (magit-section-ident-value s) value)))
                       (oref section children)))
                (if section
                    (loop (cdr rest))
                    #f))))))))

    (define (magit-section-lineage section . raw-arg)
      "Return the lineage of SECTION.
If optional RAW is non-nil, return a list of section objects, beginning
with SECTION, otherwise return a list of section types."
      (let ((raw (and (pair? raw-arg) (car raw-arg)))
            (parent (oref section parent)))
        (cons (if raw section (oref section type))
              (if parent (magit-section-lineage parent raw) '()))))

    (define-magit-local magit-insert-section--current #f)
    (define-magit-local magit-insert-section--parent #f)
    (define-magit-local magit-insert-section--oldroot #f)
    ;; ^ `:646'-`:648': "For internal use only." They are
    ;; `defvar-local`s in Emacs, so `magit-insert-section` binds them
    ;; with `call-with-buffer-local`.

    ;;----------------------------------------------------------------
    ;; Menu - `:650'
    ;;----------------------------------------------------------------

    (define magit-menu--common-value-cache #f)
    (define magit-menu--desc-values-cache '())
    ;; ^ `magit-menu-common-value` and `magit-menu--desc-values` (:652-
    ;; :653): "See function `magit-menu-common-value'." / "For internal
    ;; use only." Renamed because both names are also a generic and a
    ;; function in this file, and a Lisp-1 has one binding per name.

    (define (magit-section-context-menu menu click)
      "Populate MENU with Magit-Section commands at CLICK."
      (when-let ((section (save-excursion
                            (unless (region-active-p)
                              (mouse-set-point click))
                            (magit-section-at))))
        (unless (region-active-p)
          (set! magit--context-menu-buffer (current-buffer))
          (if-let ((alt (save-excursion
                          (mouse-set-point click)
                          (let ((hook (%hook-parameter
                                       'magit-menu-alternative-section-hook)))
                            (and hook
                                 (run-hook-with-args-until-success
                                  hook section))))))
              (begin
                (set! magit--context-menu-section alt)
                (set! section alt))
              (begin
                (set! magit--context-menu-section section)
                (magit-section-update-highlight #t))))
        (when (magit-section-content-p section)
          (%keymap-set-after menu "<magit-section-toggle>"
                             (list 'menu-item
                                   (if (oref section hidden)
                                       "Expand section"
                                       "Collapse section")
                                   'magit-section-toggle))
          (when-let* ((_ (not (oref section hidden)))
                      (children (oref section children))
                      (_ (seq-some magit-section-content-p children)))
            (when (seq-some (llama oref % hidden) children)
              (%keymap-set-after menu "<magit-section-show-children>"
                                 (list 'menu-item "Expand children"
                                       'magit-section-show-children)))
            (when (seq-some (llama not (oref % hidden)) children)
              (%keymap-set-after menu "<magit-section-hide-children>"
                                 (list 'menu-item "Collapse children"
                                       'magit-section-hide-children))))
          (%keymap-set-after menu "<separator-magit-1>" menu-bar-separator))
        (%keymap-set-after menu "<magit-describe-section>"
                           (list 'menu-item "Describe section"
                                 'magit-describe-section))
        (when-let ((map (oref section keymap)))
          (%keymap-set-after menu "<separator-magit-2>" menu-bar-separator)
          (let ((map (%keymap-value map)))
            ;; "`(when (symbolp map) (setq map (symbol-value map)))'" -
            ;; `%keymap-value` is that resolution here.
            (set! magit-menu--common-value-cache
                  (magit-menu-common-value section))
            (set! magit-menu--desc-values-cache
                  (magit-menu--desc-values section))
            (map-keymap (lambda (key binding)
                          (when (pair? binding)
                            (define-key-after menu (vector key)
                                              (copy-sequence binding))))
                        (menu-bar-keymap map))))
        menu))

    (define (magit-menu-item desc def . props-arg)
      "Return a menu item named DESC binding DEF and using PROPS.

If DESC contains a supported %-spec, substitute the
expression (magit-menu-format-desc DESC) for that.
See `magit-menu-format-desc'."
      (let ((props (if (pair? props-arg) (car props-arg) '())))
        (append
         (list 'menu-item
               (if (and (string? desc)
                        (string-match-p "%[tTvsmMx]" desc))
                   (list 'magit-menu-format-desc desc)
                   desc)
               def
               ;; "Without this, the keys for point would be shown instead
               ;; of the relevant ones from where the click occurred."
               ':keys (llama magit--menu-position-keys def))
         props)))

    (define (magit--menu-position-keys def)
      (or (ignore-errors
            (save-excursion
              (goto-char (magit-menu-position))
              (and-let ((key (cl-find-if-not
                              (lambda (key)
                                (string-match-p "\\`<[0-9]+>\\'"
                                                (key-description key)))
                              (where-is-internal def))))
                (key-description key))))
          ""))

    (define (magit-menu-position)
      "Return the position where the context-menu was invoked.
If the current command wasn't invoked using the context-menu,
then return nil."
      (and (magit--context-menu-section)
           (ignore-errors
             (posn-point (event-start
                          (vector-ref (*this-command-keys*) 0))))))

    (define (magit-menu-highlight-point-section)
      (set! magit-section-highlight-force-update #t)
      (cond-let
        ((eq? (current-buffer) magit--context-menu-buffer)
         (set! magit--context-menu-section #f))
        (#(window (get-buffer-window magit--context-menu-buffer))
         (with-selected-window window
           (set! magit--context-menu-section #f)
           (magit-section-update-highlight)))
        ((and magit--context-menu-buffer
              (with-current-buffer magit--context-menu-buffer
                (set! magit--context-menu-section #f)))))
      (set! magit--context-menu-buffer #f))

    (define magit--plural-append-es '(branch))
    ;; ^ `:751'.

    (cl-defgeneric magit-menu-common-value (_section)
      "Return some value to be used by multiple menu items.
This function is called by `magit-section-context-menu', which
stores the value in `magit-menu-common-value'.  Individual menu
items can use it, e.g., in the expression used to set their
description."
      #f)

    (define (magit-menu--desc-values section)
      (let ((type (oref section type))
            (value (oref section value))
            (multiple (magit-region-sections #f #t)))
        (list type
              value
              (format "%s %s" type value)
              (and multiple (length multiple))
              (if (memq type magit--plural-append-es) "es" "s"))))

    (define (magit-menu-format-desc format)
      "Format a string based on FORMAT and menu section or selection.
The following %-specs are allowed:
%t means \"TYPE\".
%T means \"TYPE\", or \"TYPEs\" if multiple sections are selected.
%v means \"VALUE\".
%s means \"TYPE VALUE\".
%m means \"TYPE VALUE\", or \"COUNT TYPEs\" if multiple sections
   are selected.
%M means \"VALUE\", or \"COUNT TYPEs\" if multiple sections are
   selected.
%x means the value of `magit-menu-common-value'."
      (pcase-let* ((`(,type ,value ,single ,count ,suffix)
                    magit-menu--desc-values-cache)
                   (multiple (and count (format "%s %s%s"
                                                count type suffix))))
        (format-spec format
                     (list (cons #\t type)
                           (cons #\T (format "%s%s"
                                             type (if count suffix "")))
                           (cons #\v value)
                           (cons #\s single)
                           (cons #\m (or multiple single))
                           (cons #\M (or multiple value))
                           (cons #\x (format "%s" magit-menu--common-value-cache))))))

    (define-advice context-menu-region (:around (fn menu click) magit-section-mode)
      "Disable in `magit-section-mode' buffers."
      (if (derived-mode-p 'magit-section-mode)
          menu
          (funcall fn menu click)))

    ;;----------------------------------------------------------------
    ;; Commands - `:800'
    ;;;;; Movement - `:801'
    ;;----------------------------------------------------------------

    (define-command (magit-section-forward)
      "Move to the beginning of the next visible section."
      (interactive '())
      (if (eobp)
          (user-error "No next section")
          (let ((section (magit-current-section)))
            (if (oref section parent)
                (let ((next (and (not (oref section hidden))
                                 (not (= (%pos (oref section end))
                                         (+ (point) 1)))
                                 (let ((children (oref section children)))
                                   (and (pair? children) (car children))))))
                  (while-e (and section (not next))
                    (unless (begin
                              (set! next
                                    (let ((sibs (magit-section-siblings
                                                 section 'next)))
                                      (and (pair? sibs) (car sibs))))
                              next)
                      (set! section (oref section parent))))
                  (if next
                      (magit-section-goto next)
                      (user-error "No next section")))
                (magit-section-goto 1)))))

    (define-command (magit-section-backward)
      "Move to the beginning of the current or the previous visible section.
When point is at the beginning of a section then move to the
beginning of the previous visible section.  Otherwise move to
the beginning of the current section."
      (interactive '())
      (if (bobp)
          (user-error "No previous section")
          (let ((section (magit-current-section))
                (children #f))
            (cond
             ((and (= (point) (- (%pos (oref section end)) 1))
                   (begin (set! children (oref section children))
                          (pair? children)))
              (magit-section-goto (car (last children))))
             ((and (oref section parent)
                   (not (= (point) (%pos (oref section start)))))
              (magit-section-goto section))
             (else
              (let ((prev (let ((sibs (magit-section-siblings section 'prev)))
                            (and (pair? sibs) (car sibs)))))
                (if prev
                    (while-e (and (not (oref prev hidden))
                                  (begin (set! children (oref prev children))
                                         (pair? children)))
                      (set! prev (car (last children))))
                    (set! prev (oref section parent)))
                (cond (prev
                       (magit-section-goto prev))
                      ((oref section parent)
                       (user-error "No previous section"))
                      ;; Eob special cases.
                      ((not (get-text-property (- (point) 1) 'invisible))
                       (magit-section-goto -1))
                      (else
                       (goto-char (previous-single-property-change
                                   (- (point) 1) 'invisible))
                       (forward-line -1)
                       (magit-section-goto (magit-current-section))))))))))

    (define-command (magit-section-up)
      "Move to the beginning of the parent section."
      (interactive '())
      (if-let ((parent (oref (magit-current-section) parent)))
          (magit-section-goto parent)
          (user-error "No parent section")))

    (define-command (magit-section-forward-sibling)
      "Move to the beginning of the next sibling section.
If there is no next sibling section, then move to the parent."
      (interactive '())
      (cond-let
        #(#(current (magit-current-section)))
        ((not (oref current parent))
         (magit-section-goto 1))
        (#(next (let ((sibs (magit-section-siblings current 'next)))
                  (and (pair? sibs) (car sibs))))
         (magit-section-goto next))
        ((magit-section-forward))))

    (define-command (magit-section-backward-sibling)
      "Move to the beginning of the previous sibling section.
If there is no previous sibling section, then move to the parent."
      (interactive '())
      (cond-let
        #(#(current (magit-current-section)))
        ((not (oref current parent))
         (magit-section-goto -1))
        (#(previous (let ((sibs (magit-section-siblings current 'prev)))
                      (and (pair? sibs) (car sibs))))
         (magit-section-goto previous))
        ((magit-section-backward))))

    (define-command (magit-mouse-set-point event promote-to-region)
      "Like `mouse-set-point' but also call `magit-mouse-set-point-hook'."
      (interactive "e\np")
      (mouse-set-point event promote-to-region)
      (run-hook-with-args magit-mouse-set-point-hook
                          (magit-current-section)))

    (define (magit-section-goto arg)
      "Run `magit-section-movement-hook'.
See info node `(magit)Section Movement'."
      (cond ((integer? arg)
             (forward-line arg)
             (set! arg (magit-current-section)))
            (else (goto-char (%pos (oref arg start)))))
      (run-hook-with-args magit-section-movement-hook arg))

    (define (magit-section-set-window-start section)
      "Ensure the beginning of SECTION is visible."
      (unless (pos-visible-in-window-p (%pos (oref section end)))
        (set-window-start (selected-window) (%pos (oref section start)))))

    (define (%global-key-binding keys)
      ;; `keymap.el`'s `global-key-binding` (Emacs 29): "Find the binding
      ;; of KEY in the current global map." The tree's global map is
      ;; `*default-keymap*`.
      (lookup-key *default-keymap* keys))

    (define (%bound-to-tab-next? keys)
      ;; The C's `(eq (global-key-binding keys) 'tab-next)`. A binding is
      ;; a procedure (or command record) here, not a symbol, so the test
      ;; is the bound command's name.
      (let ((binding (%global-key-binding keys)))
        (and binding
             (let ((record (command-record-of binding)))
               (and record
                    (let ((name (command-name record)))
                      (or (string=? name "tab-next")
                          (string=? name "tab-bar-switch-to-next-tab"))))))))

    (define-syntax magit-define-section-jumper
      ;; "Define an interactive function to go to some section.
      ;; Together TYPE and VALUE identify the section.
      ;; HEADING is the displayed heading of the section."
      ;;
      ;; **Named gap**: the C expands to `transient-define-suffix`, whose
      ;; `:description`/`:inapt-if-not`/`:if` entries decorate a transient
      ;; menu; transient.el is not ported, so this is the command alone -
      ;; the same interactive spec and the same body.
      ;;--------------------------------------------------------------
      (lambda (stx)
        (syntax-case stx ()
          ((_ name heading type value inserter properties ...)
           (let* ((heading-datum (syntax->datum #'heading))
                  (name-id (datum->syntax stx (syntax->datum #'name)))
                  (type-id (datum->syntax stx (syntax->datum #'type)))
                  (not-found (format "Section \"%s\" wasn't found"
                                     heading-datum)))
             (quasisyntax
              (define-command (#,name-id . %args)
                #,(datum->syntax
                   stx
                   (format "Jump to the section \"%s\".
With a prefix argument also expand it." heading-datum))
                #,(datum->syntax stx '(interactive "P"))
                (let* ((expand (and (pair? %args) (car %args)))
                       (section (magit-get-section
                                 (cons (cons (quote #,type-id) #,(syntax value))
                                       (magit-section-ident
                                        (magit-root-section))))))
                  (cond-let
                    (section
                     (goto-char (%pos (oref section start)))
                     (when expand
                       (with-local-quit (magit-section-show section))
                       (recenter 0)))
                    (#t (message #,(datum->syntax stx not-found))))))))))))

    (define (magit--register-section-jumper!
             command heading type value inserter)
      ;; The transient half of `magit-define-section-jumper'
      ;; (`magit-section.el:911'): the macro expands to
      ;; `transient-define-suffix' with a `:description', an `:if' that
      ;; asks whether this mode's sections hook inserts the section, and
      ;; an `:inapt-if-not' that asks whether the section is present.
      ;; The four libraries below still write the command bodies out (the
      ;; macro could not be used before transient was ported), so they
      ;; register the same prototype here.
      ;;--------------------------------------------------------------
      (transient--register-suffix!
       command transient-suffix
       (list ':description heading
             ':inapt-if-not
             (lambda ()
               (magit-get-section
                (cons (cons type value)
                      (magit-section-ident (magit-root-section)))))
             ':if
             (lambda ()
               ;; `(symbol-value (intern (format "%s-sections-hook"
               ;; (substring (symbol-name major-mode) 0 -5))))' - the
               ;; mode's hook comes from the registry `magit-section'
               ;; keeps for every sections hook (`%hook-parameter').
               (let* ((name (symbol->string (major-mode)))
                      (stem (if (string-suffix-p "-mode" name)
                                (substring name 0 (- (%length name) 5))
                                name))
                      (hook (hashq-ref
                             %section-hook-parameters
                             (string->symbol
                              (string-append stem "-sections-hook"))
                             #f)))
                 (and hook
                      (let loop ((wanted (if (procedure? inserter)
                                             (list inserter)
                                             inserter)))
                        (cond ((null? wanted) #f)
                              ((memq (car wanted) (hook)) #t)
                              (else (loop (cdr wanted)))))))))))

    ;;;;; Visibility - `:943'

    (define-command (magit-section-show section)
      "Show the body of the current section."
      (interactive (list (magit-current-section)))
      (oset section hidden #f)
      (magit-section--opportunistic-wash section)
      (magit-section--opportunistic-paint section)
      (when$ (oref section content)
        (remove-overlays $ (oref section end) 'invisible #t))
      (magit-section-maybe-update-visibility-indicator section)
      (magit-section-maybe-cache-visibility section)
      (dolist (child (oref section children))
        (if (oref child hidden)
            (magit-section-hide child)
            (magit-section-show child))))

    (define-command (magit-section-hide section)
      "Hide the body of the current section."
      (interactive (list (magit-current-section)))
      (if (eq? section (magit-root-section))
          (user-error "Cannot hide root section")
          (begin
            (oset section hidden #t)
            (when-let ((beg (oref section content)))
              (let ((end (oref section end)))
                (when (< (%pos beg) (point) (%pos end))
                  (goto-char (%pos (oref section start))))
                (remove-overlays beg end 'invisible #t)
                (let ((o (make-overlay beg end)))
                  (overlay-put o 'evaporate #t)
                  (overlay-put o 'invisible #t)
                  (overlay-put o 'cursor-intangible #t))))
            (magit-section-maybe-update-visibility-indicator section)
            (magit-section-maybe-cache-visibility section))))

    (define-command (magit-section-toggle section)
      "Toggle visibility of the body of the current section."
      (interactive (list (magit-current-section)))
      (cond ((eq? section (magit-root-section))
             (user-error "Cannot hide root section"))
            ((oref section hidden)
             (magit-section-show section))
            ((magit-section-hide section))))

    (define-command (magit-section-toggle-children section)
      "Toggle visibility of bodies of children of the current section."
      (interactive (list (magit-current-section)))
      (let* ((children (oref section children))
             (show (seq-some (llama oref % hidden) children)))
        (dolist (c children)
          (oset c hidden show)))
      (magit-section-show section))

    (define-command (magit-section-show-children section . depth-arg)
      "Recursively show the bodies of children of the current section.
With a prefix argument show children that deep and hide deeper
children."
      (interactive (list (magit-current-section)))
      (let ((depth (and (pair? depth-arg) (car depth-arg))))
        (magit-section-show-children-1 section depth)
        (magit-section-show section)))

    (define (magit-section-show-children-1 section . depth-arg)
      (let ((depth (and (pair? depth-arg) (car depth-arg))))
        (dolist (child (oref section children))
          (oset child hidden #f)
          (if depth
              (if (> depth 0)
                  (magit-section-show-children-1 child (- depth 1))
                  (magit-section-hide child))
              (magit-section-show-children-1 child)))))

    (define-command (magit-section-hide-children section)
      "Recursively hide the bodies of children of the current section."
      (interactive (list (magit-current-section)))
      (mapc magit-section-hide (oref section children)))

    (define-command (magit-section-show-headings section)
      "Recursively show headings of children of the current section.
Only show the headings, previously shown text-only bodies are
hidden."
      (interactive (list (magit-current-section)))
      (magit-section-show-headings-1 section)
      (magit-section-show section))

    (define (magit-section-show-headings-1 section)
      (dolist (child (oref section children))
        (oset child hidden #f)
        (when (or (oref child children)
                  (not (oref child content)))
          (magit-section-show-headings-1 child))))

    (define-command (magit-section-cycle section)
      "Cycle visibility of current section and its children.

If this command is invoked using \\`C-<tab>' and that is globally bound
to `tab-next', then this command pivots to behave like that command, and
you must instead use \\`C-c TAB' to cycle section visibility."
      (interactive (list (magit-current-section)))
      (cond-let
        ((and (equal? (*this-command-keys*) (kbd "C-<tab>"))
              (%bound-to-tab-next? (kbd "C-<tab>")))
         (funcall (%global-key-binding (kbd "C-<tab>"))
                  (current-prefix-arg)))
        ((eq? section (magit-root-section))
         (magit-section-cycle-global))
        ((oref section hidden)
         (magit-section-show section)
         (magit-section-hide-children section))
        #(#(children (oref section children)))
        ((and (seq-some (llama oref % hidden) children)
              (seq-some (llama oref % children) children))
         (magit-section-show-headings section))
        ((seq-some magit-section-hidden-body children)
         (magit-section-show-children section))
        ((magit-section-hide section))))

    (define-command (magit-section-cycle-global)
      "Cycle visibility of all sections in the current buffer."
      (interactive '())
      (cond-let
        #(#(children (oref (magit-root-section) children)))
        ((and (seq-some (llama oref % hidden) children)
              (seq-some (llama oref % children) children))
         (magit-section-show-headings (magit-root-section)))
        ((seq-some magit-section-hidden-body children)
         (magit-section-show-children (magit-root-section)))
        ((mapc magit-section-hide children))))

    (define (magit-section-hidden section)
      "Return t if the content of SECTION or of any ancestor is hidden.
Ignore whether the body of any of SECTION's descendants is hidden.
When the status of descendants is irrelevant but that of ancestors
matters, instead use `magit-section-hidden-body'."
      (or (oref section hidden)
          (let ((parent (oref section parent)))
            (and parent (magit-section-hidden parent)))))

    (define (magit-section-hidden-body section . pred-arg)
      "Return t if the content of SECTION or of any descendant is hidden.
Ignore whether the body of any of SECTION's ancestors is hidden;
if you need that use `magit-section-hidden'."
      (let ((pred (and (pair? pred-arg) (car pred-arg))))
        (if-let ((children (oref section children)))
            ((or pred seq-some) magit-section-hidden-body children)
            (and (oref section content)
                 (oref section hidden)))))

    (define magit-section-invisible-p magit-section-hidden)
    ;; ^ `:1094': "(defalias 'magit-section-invisible-p
    ;; #'magit-section-hidden)".

    (define (magit-section-content-p section)
      "Return non-nil if SECTION has content or an unused washer function."
      (with-slots (content end washer) section
        (and content (or (not (= (%pos content) (%pos end))) washer))))

    (define-command (magit-section-show-level level)
      "Show surrounding sections up to LEVEL.
Likewise hide sections at higher levels.  If the region selects multiple
sibling sections, act on all marked trees.  If LEVEL is negative, show
all sections up to the absolute value of that, not just surrounding
sections."
      (interactive "p")
      (if (< level 0)
          (let ((s (magit-current-section)))
            (set! level (- level))
            (while-e (> (- (length (magit-section-ident s)) 1) level)
              (set! s (oref s parent))
              (goto-char (%pos (oref s start))))
            (magit-section-show-children (magit-root-section) (- level 1)))
          (dolist (section (or (magit-region-sections)
                               (list (magit-current-section))))
            (cl-do* ((s section (oref s parent))
                     (i (- (length (magit-section-ident s)) 1) (decf i)))
                ((cond ((< i level)
                        (magit-section-show-children s (- level i 1))
                        #t)
                       ((= i level) (magit-section-hide s) #t))
                 (magit-section-goto s))))))

    (define-command (magit-section-show-level-1)
      "Show surrounding sections on first level."
      (interactive '())
      (magit-section-show-level 1))

    (define-command (magit-section-show-level-1-all)
      "Show all sections on first level."
      (interactive '())
      (magit-section-show-level -1))

    (define-command (magit-section-show-level-2)
      "Show surrounding sections up to second level."
      (interactive '())
      (magit-section-show-level 2))

    (define-command (magit-section-show-level-2-all)
      "Show all sections up to second level."
      (interactive '())
      (magit-section-show-level -2))

    (define-command (magit-section-show-level-3)
      "Show surrounding sections up to third level."
      (interactive '())
      (magit-section-show-level 3))

    (define-command (magit-section-show-level-3-all)
      "Show all sections up to third level."
      (interactive '())
      (magit-section-show-level -3))

    (define-command (magit-section-show-level-4)
      "Show surrounding sections up to fourth level."
      (interactive '())
      (magit-section-show-level 4))

    (define-command (magit-section-show-level-4-all)
      "Show all sections up to fourth level."
      (interactive '())
      (magit-section-show-level -4))

    (define-command (magit-mouse-toggle-section event)
      "Toggle visibility of the clicked section.
Clicks outside either the section heading or the left fringe are
silently ignored."
      (interactive "e")
      (let* ((pos (event-start event))
             (section (magit-section-at (posn-point pos))))
        (if (eq? (posn-area pos) 'left-fringe)
            (when section
              (while-e (not (magit-section-content-p section))
                (set! section (oref section parent)))
              (unless (eq? section (magit-root-section))
                (goto-char (%pos (oref section start)))
                (magit-section-toggle section)))
            (magit-section-toggle section))))

    ;;;;; Auxiliary - `:1180'

    (define-command (magit-describe-section-briefly . args)
      "Show information about SECTION or the section at point.
With a prefix argument show the section identity instead of the
section lineage.  This command is intended for debugging purposes.
Non-interactively, just return the information.  Interactively,
or when INTERACTIVE is non-nil, show the section in the echo area."
      (interactive (list (magit-current-section) (current-prefix-arg) #t))
      ;; Emacs: `(cl-defun magit-describe-section-briefly
      ;; (&optional section ident interactive))' - three optionals, which
      ;; are a rest parameter here.
      (let ((section (if (pair? args) (car args) #f))
            (ident (if (and (pair? args) (pair? (cdr args)))
                       (cadr args)
                       #f))
            (interactive (if (and (pair? args) (pair? (cdr args))
                                  (pair? (cddr args)))
                             (car (cddr args))
                             #f)))
      (unless section
        (set! section (magit-current-section)))
      (let ((str (format "#<%s %S %S %s-%s%s>"
                         ;; `%s` of an EIEIO class prints its name, which
                         ;; is what `eieio-object-class` answers here once
                         ;; turned back into a symbol.
                         (eieio-object-class-name section)
                         (let ((val (oref section value)))
                           (cond ((string? val)
                                  (substring-no-properties val))
                                 ((eieio-object-p val)
                                  (cl-prin1-to-string val))
                                 (else val)))
                         (if ident
                             (magit-section-ident section)
                           (apply vector (magit-section-lineage section)))
                         (let ((s (oref section start)))
                           (and s (if (markerp s) (marker-position s) s)))
                         (let ((m (oref section content)))
                           (if m
                               (format "[%s-]"
                                       (if (markerp m) (marker-position m) m))
                               ""))
                         (let ((e (oref section end)))
                           (and e (if (markerp e) (marker-position e) e))))))
        (when interactive
          (message "%s" str))
        str)))

    (cl-defmethod cl-print-object ((section magit-section) stream)
      "Print `magit-describe-section' result of SECTION."
      (princ (magit-describe-section-briefly section) stream))

    (define-command (magit-describe-section section interactive-p)
      "Show information about the section at point.

The main purpose of this command is to direct the user to the function
used to insert the section at point, and to the hook, from which that
function is called.  This information is useful, for example, if one
wants to stop displaying a certain section.  Or if one wants to learn
about related options.

That function may also be responsible for inserting the parent and
siblings of the section at point.  If that is the case, this command
identifies that ancestor section, not the actual section at point.

Use `magit-describe-section-briefly' to always identify precisely the
innermost section at point."
      (interactive (list (magit-current-section) #t))
      (let ((inserter-section section))
        (while-e (and inserter-section (not (oref inserter-section inserter)))
          (set! inserter-section (oref inserter-section parent)))
        (when (and inserter-section (oref inserter-section inserter))
          (set! section inserter-section)))
      (pcase (oref section inserter)
        (`((,hook ,fun) . ,src-src)
         (help-setup-xref (list 'magit-describe-section section) interactive-p)
         (with-help-window (help-buffer)
           (with-current-buffer (*standard-output*)
             (insert (format-message
                      "%s\n  is inserted by `%s'\n  from `%s'"
                      (magit-describe-section-briefly section)
                      (make-text-button
                       (symbol->string (%function-name fun)) #f
                       ':type 'help-function
                       'help-args (list fun))
                      (make-text-button
                       (symbol->string (%section-hook-name hook)) #f
                       ':type 'help-variable
                       'help-args (list (%section-hook-name hook)))))
             (pcase-dolist (`(,hook ,fun) src-src)
               (insert (format-message
                        ",\n  called by `%s'\n  from `%s'"
                        (make-text-button
                         (symbol->string (%function-name fun)) #f
                         ':type 'help-function
                         'help-args (list fun))
                        (make-text-button
                         (symbol->string (%section-hook-name hook)) #f
                         ':type 'help-variable
                         'help-args (list (%section-hook-name hook))))))
             (insert ".\n\n")
             (insert
              (format-message
               "`%s' is "
               (make-text-button
                (symbol->string (%function-name fun)) #f
                ':type 'help-function 'help-args (list fun))))
             (describe-function-1 fun))))
        (_ (message "%s, inserter unknown"
                    (magit-describe-section-briefly section)))))

    ;;----------------------------------------------------------------
    ;; Match - `:1273'
    ;;----------------------------------------------------------------

    (cl-defun magit-section-match (condition &optional (section (magit-current-section)))
      "Return t if SECTION matches CONDITION.

SECTION defaults to the section at point.  If SECTION is not
specified and there also is no section at point, then return
nil.

CONDITION can take the following forms:
  (CONDITION...)  matches if any of the CONDITIONs matches.
  [CLASS...]      matches if the section's class is the same
                  as the first CLASS or a subclass of that;
                  the section's parent class matches the
                  second CLASS; and so on.
  [* CLASS...]    matches sections that match [CLASS...] and
                  also recursively all their child sections.
  CLASS           matches if the section's class is the same
                  as CLASS or a subclass of that; regardless
                  of the classes of the parent sections.

Each CLASS should be a class symbol, identifying a class that
derives from `magit-section'.  For backward compatibility CLASS
can also be a \"type symbol\".  A section matches such a symbol
if the value of its `type' slot is `eq'.  If a type symbol has
an entry in `magit--section-type-alist', then a section also
matches that type if its class is a subclass of the class that
corresponds to the type as per that alist.

Note that it is not necessary to specify the complete section
lineage as printed by `magit-describe-section-briefly', unless
of course you want to be that precise."
      (and section (magit-section-match-1 condition section)))

    (define (magit-section-match-1 condition section)
      (cl-assert condition)
      (and section
           (if (list? condition)
               (seq-find (lambda (c) (magit-section-match-1 c section))
                         condition)
               (magit-section-match-2 (if (symbol? condition)
                                          (list condition)
                                          (cl-coerce condition 'list))
                                    section))))

    (define (magit-section-match-2 condition section)
      (if (and (pair? condition) (eq? (car condition) '*))
          (or (magit-section-match-2 (cdr condition) section)
              (let ((parent (oref section parent)))
                (and parent
                     (magit-section-match-2 condition parent))))
          (and (cond-let
                 #(#(c (if (pair? condition) (car condition) #f)))
                 ((class-p c) (cl-typep section c))
                 (#(class (let ((cell (assq c magit--section-type-alist)))
                            (and (pair? cell) (cdr cell))))
                  (cl-typep section class))
                 ((eq? (oref section type) c)))
               (let ((condition (cdr condition)))
                 ;; Emacs's `(not (setq condition (cdr condition)))':
                 ;; a nil cdr is `()` here, which is true, so the test is
                 ;; the tree's `!NILP`.
                 (or (not (%magit-nonnil condition))
                     (let ((parent (oref section parent)))
                       (and parent
                            (magit-section-match-2 condition parent))))))))

    (define (magit-section-value-if condition . section-arg)
      "If the section at point matches CONDITION, then return its value.

If optional SECTION is non-nil then test whether that matches
instead.  If there is no section at point and SECTION is nil,
then return nil.  If the section does not match, then return
nil.

See `magit-section-match' for the forms CONDITION can take."
      (let* ((section (and (pair? section-arg) (car section-arg)))
             (s (or section (magit-current-section))))
        (and s
             (if (magit-section-match condition s)
                 (oref s value)
                 #f))))

    (define (%magit-section-case-expand clauses it)
      ;; Emacs's `magit-section-case' builds `(cond CLAUSE...)' with
      ;; `mapcar' over the clauses. This Guile has no `syntax->list', so
      ;; the clauses are walked as a syntax list instead and the `cond'
      ;; is emitted as nested `if's - the same tests in the same order.
      ;; A `t' clause becomes the `else' arm. IT is the call-site `it'
      ;; syntax object, spliced in as both the test's operand and the
      ;; binding the body refers to.
      ;;--------------------------------------------------------------
      (syntax-case clauses ()
        (() (quasisyntax #f))
        (((test body ...) rest ...)
         (if (memv (syntax->datum (syntax test)) '(t #t))
             (quasisyntax (begin body ...))
             (let ((rest-form (%magit-section-case-expand
                               (syntax (rest ...)) it)))
               (quasisyntax (if (and #,it (magit-section-match-1 'test #,it))
                                (begin body ...)
                                #,rest-form)))))))

    (define-syntax magit-section-case
      ;; "Choose among clauses on the type of the section at point.
      ;;
      ;; Each clause looks like (CONDITION BODY...).  The type of the
      ;; section is compared against each CONDITION; the BODY forms of the
      ;; first match are evaluated sequentially and the value of the last
      ;; form is returned.  Inside BODY the symbol `it' is bound to the
      ;; section at point.  If no clause succeeds or if there is no
      ;; section at point, return nil.
      ;;
      ;; See `magit-section-match' for the forms CONDITION can take.
      ;; Additionally a CONDITION of t is allowed in the final clause, and
      ;; matches if no other CONDITION match, even if there is no section
      ;; at point."
      (lambda (stx)
        (syntax-case stx ()
          ((_ clause ...)
           (let ((it (datum->syntax stx 'it)))
             (quasisyntax
              (let ((#,it (magit-current-section)))
                #,(%magit-section-case-expand (syntax (clause ...)) it))))))))

    (define (magit-section-match-assoc section alist)
      "Return the value associated with SECTION's type or lineage in ALIST."
      (seq-some (pcase-lambda (`(,key . ,val))
                  (and (magit-section-match-1 key section) val))
                alist))

    ;;----------------------------------------------------------------
    ;; Create - `:1377'
    ;;----------------------------------------------------------------

    (define-syntax magit-insert-section
      ;; "Insert a section at point.
      ;;
      ;; Create a section object of type CLASS, storing VALUE in its
      ;; `value' slot, and insert the section at point.  CLASS is a
      ;; subclass of `magit-section' or has the form `(eval FORM)', in
      ;; which case FORM is evaluated at runtime and should return a
      ;; subclass.  In other places a sections class is often referred
      ;; to as its \"type\".
      ;;
      ;; ... (the rest of the C's docstring is in magit-section.el; the
      ;; points that matter to a reader of this expansion:)
      ;;
      ;; BODY inserts the section's heading and body. Optional NAME, if
      ;; specified, has to be a symbol, which is then bound to the object
      ;; of the section being inserted.
      ;;
      ;; Emacs expands this to a `let*' that binds the three variables
      ;; `magit-insert-section--current', `--oldroot' and `--parent'
      ;; dynamically. Those are `defvar-local's here (an accessor pair
      ;; over a buffer slot), so their dynamic binding is
      ;; `call-with-buffer-local', the tree's spelling of Emacs's `let'
      ;; of a buffer-local (`specbind' saves and restores the buffer's
      ;; value). `catch'/'throw' are Guile's: the `cancel-section' tag is
      ;; the same interned symbol `magit-cancel-section' throws.
      ;;--------------------------------------------------------------
      (lambda (stx)
        (define (build name class spec body)
          ;; SPEC is the syntax object of the section spec's tail
          ;; (VALUE HIDE ARGS...).
          (let* ((class-datum (syntax->datum class))
                 (eval-form? (and (pair? class-datum)
                                  (eq? (car class-datum) 'eval)))
                 (obj (datum->syntax stx (gensym "section"))))
            (syntax-case spec ()
              (() (build/1 name class eval-form? obj #f #f '() body))
              ((value) (build/1 name class eval-form? obj (syntax value) #f '() body))
              ((value hide) (build/1 name class eval-form? obj (syntax value) (syntax hide) '() body))
              ((value hide arg ...)
               (build/1 name class eval-form? obj (syntax value) (syntax hide)
                        (syntax (arg ...)) body)))))
        (define (build/1 name class eval-form? obj value hide args body)
          (let ((class-expr (if eval-form?
                                (syntax-case class ()
                                  ((_ form) (syntax form))
                                  (_ (syntax #f)))
                                (quasisyntax (quote #,class)))))
            (quasisyntax
             (let ((#,obj (magit-insert-section--create
                           #,class-expr #,value #,hide #,@args)))
               (call-with-buffer-local 'magit-insert-section--current #,obj
                 (lambda ()
                   (let ((oldroot
                          (or (magit-insert-section--oldroot)
                              (and (not (magit-insert-section--parent))
                                   (prog1 (magit-root-section)
                                     (set!magit-root-section #,obj))))))
                     (call-with-buffer-local 'magit-insert-section--oldroot oldroot
                       (lambda ()
                         (call-with-buffer-local 'magit-insert-section--parent #,obj
                           (lambda ()
                             (catch 'cancel-section
                               (lambda ()
                                 #,@(if name
                                        (list (quasisyntax
                                               (let ((#,name #,obj))
                                                 #,@body)))
                                        body)
                                 (magit-insert-section--finish #,obj))
                               (lambda (key . vals) #f))
                             #,obj)))))))))))
        (syntax-case stx ()
          ((_ (class . spec) body ...)
           (build #f (syntax class) (syntax spec) (syntax (body ...))))
          ((_ name (class . spec) body ...)
           (if (identifier? (syntax name))
               (build (syntax name) (syntax class) (syntax spec)
                      (syntax (body ...)))
               (syntax-violation 'magit-insert-section
                                 "Bad section spec" stx))))))

    (define (magit-insert-section--create class value hide . args)
      "Create a section object of CLASS with VALUE, HIDE and ARGS."
      (let ((type #f))
        (if (class-p class)
            (let ((cell (rassq class magit--section-type-alist)))
              (set! type (or (and (pair? cell) (car cell)) class)))
            (begin
              (set! type class)
              (let ((cell (assq class magit--section-type-alist)))
                (set! class (or (and (pair? cell) (cdr cell))
                                'magit-section)))))
        (let ((obj (apply make-instance
                          (if (symbol? class) class (eieio-class-name class))
                          ':type type
                          args)))
          (oset obj value value)
          (oset obj parent (magit-insert-section--parent))
          (oset obj start (if (magit-section-inhibit-markers)
                              (point)
                              (point-marker)))
          (unless (slot-boundp obj 'hidden)
            (oset obj hidden
                  (let ((set #f) (old #f))
                    (cond
                     ((begin
                        (set! set (run-hook-with-args-until-success
                                   magit-section-set-visibility-hook obj))
                        (%magit-nonnil set))
                      (eq? set 'hide))
                     ((begin
                        (set! old (and (not (magit-section-preserve-visibility))
                                       (magit-insert-section--oldroot)
                                       (magit-get-section
                                        (magit-section-ident obj)
                                        (magit-insert-section--oldroot))))
                        (%magit-nonnil old))
                      (oref old hidden))
                     ((begin
                        (set! set (magit-section-match-assoc
                                   obj (magit-section-initial-visibility-alist)))
                        (%magit-nonnil set))
                      (eq? (if (procedure? set) (set obj) set) 'hide))
                     (else hide)))))
          (unless (oref obj keymap)
            (let ((type (oref obj type)))
              (oset obj keymap
                    (or (let ((sym (intern (format "magit-%s-section-map" type))))
                          (and (keymap-by-name sym) sym))
                        (let ((sym (intern (format "forge-%s-section-map" type))))
                          (and (keymap-by-name sym) sym))))))
          obj)))

    (define (magit-insert-section--finish obj)
      (run-hooks magit-insert-section-hook)
      (if (magit-section-inhibit-markers)
          (oset obj end (point))
          (begin
            (oset obj end (point-marker))
            (set-marker-insertion-type (oref obj start) #t)))
      (cond
       ((eq? obj (magit-root-section))
        (when (eq? (magit-section-inhibit-markers) 'delay)
          (set!magit-section-inhibit-markers #f)
          (magit-map-sections
           (lambda (section)
             (oset section start (copy-marker (oref section start) #t))
             (oset section end   (copy-marker (oref section end)   #t))))))
       (else
        (magit-section--set-section-properties obj)
        (magit-section-maybe-add-heading-map obj)
        (when (pair? (oref obj children))
          (magit-insert-child-count obj))
        (if (magit-section-insert-in-reverse)
            (let ((parent (oref obj parent)))
              (oset parent children (cons obj (oref parent children))))
            (let ((parent (oref obj parent)))
              (oset parent children
                    (nconc (oref parent children)
                           (list obj)))))))
      (when (magit-section-insert-in-reverse)
        (oset obj children (nreverse (oref obj children)))))

    (define (magit-cancel-section . if-empty-arg)
      "Cancel inserting the section that is currently being inserted.

Canceling returns from the inner most use of `magit-insert-section' and
removes all text that was inserted by that.

If optional IF-EMPTY is non-nil, then only cancel the section, if it is
empty.  If a section is split into a heading and a body (i.e., when its
`content' slot is non-nil), then only check if the body is empty."
      (let ((if-empty (and (pair? if-empty-arg) (car if-empty-arg))))
        (when (and (magit-insert-section--current)
                   (or (not if-empty)
                       (= (point)
                          (%pos (or (oref (magit-insert-section--current) content)
                                    (oref (magit-insert-section--current) start))))))
          (if (eq? (magit-insert-section--current) (magit-root-section))
              (insert "(empty)\n")
              (begin
                (delete-region (oref (magit-insert-section--current) start)
                               (point))
                (set!magit-insert-section--current #f)
                (throw 'cancel-section #f))))))

    (define (magit-insert-heading . args)
      "Insert the heading for the section currently being inserted.

This function should only be used inside `magit-insert-section'.

When called without any arguments, then just set the `content'
slot of the object representing the section being inserted to
a marker at `point'.  The section should only contain a single
line when this function is used like this.

When called with arguments ARGS, which have to be strings, or
nil, then insert those strings at point.  The section should not
contain any text before this happens and afterwards it should
again only contain a single line.  If the `face' property is set
anywhere inside any of these strings, then insert all of them
unchanged.  Otherwise use the `magit-section-heading' face for
all inserted text.

The `content' property of the section object is the end of the
heading (which lasts from `start' to `content') and the beginning
of the the body (which lasts from `content' to `end').  If the
value of `content' is nil, then the section has no heading and
its body cannot be collapsed.  If a section does have a heading,
then its height must be exactly one line, including a trailing
newline character.  This isn't enforced, you are responsible for
getting it right.  The only exception is that this function does
insert a newline character if necessary

If provided, optional CHILD-COUNT must evaluate to an integer or
boolean.  If t, then the count is determined once the children have been
inserted, using `magit-insert-child-count' (which see).  For historic
reasons, if the heading ends with \":\", the count is substituted for
that, at this time as well.  If `magit-section-show-child-count' is nil,
no counts are inserted

\\n(fn [CHILD-COUNT] &rest STRINGS)"
      (when (pair? args)
        (let ((count (and (or (integer? (car args))
                              (boolean? (car args)))
                          (car args)))
              (heading #f))
          (when (or (integer? (car args)) (boolean? (car args)))
            (set! args (cdr args)))
          (set! heading (apply concat args))
          (insert (if (or (text-property-not-all 0 (string-length heading)
                                                 'font-lock-face #f heading)
                          (text-property-not-all 0 (string-length heading)
                                                 'face #f heading))
                      heading
                    (propertize heading 'font-lock-face 'magit-section-heading)))
          (when (and count (magit-section-show-child-count))
            (insert (propertize (format " (%s)" count)
                                'font-lock-face 'magit-section-child-count)))))
      (unless (bolp)
        (insert #\newline))
      (oset (magit-insert-section--current) content
            (if (magit-section-inhibit-markers) (point) (point-marker))))

    (define-syntax magit-insert-section-body
      ;; "Use BODY to insert the section body, once the section is
      ;; expanded. If the section is expanded when it is created, then
      ;; this is like `progn'.  Otherwise BODY isn't evaluated until the
      ;; section is explicitly expanded."
      ;;
      ;; Emacs makes three gensyms with `make-symbol' and splices them
      ;; into a backquote. `with-syntax' is the hygienic way to inject a
      ;; macro-time identifier here (a quasisyntax template would need
      ;; `unsyntax' for the same job). The washer is a procedure, as the
      ;; class's slot is.
      ;;--------------------------------------------------------------
      (lambda (stx)
        (syntax-case stx ()
          ((_ body ...)
           (with-syntax ((f (datum->syntax stx (gensym "f")))
                         (s (datum->syntax stx (gensym "s")))
                         (l (datum->syntax stx (gensym "l"))))
             (syntax
              (let ((f (lambda () body ...)))
                (if (oref (magit-insert-section--current) hidden)
                    (oset (magit-insert-section--current) washer
                          (let ((s (magit-insert-section--current)))
                            (lambda ()
                              (let ((l (magit-section-lineage s #t)))
                                (dolist (s l)
                                  (set-marker-insertion-type (oref s end) #t))
                                (funcall f)
                                (dolist (s l)
                                  (set-marker-insertion-type (oref s end) #f))
                                (magit-section--set-section-properties s)
                                (magit-section-maybe-remove-heading-map s)
                                (magit-section-maybe-remove-visibility-indicator s)))))
                    (funcall f)))))))))

    (define (magit-insert-headers hook)
      (let* ((header-sections '())
             (fn (lambda ()
                   (push (magit-insert-section--current) header-sections))))
        (dynamic-wind
         (lambda () #f)
         (lambda ()
           (add-hook magit-insert-section-hook fn -90 #t)
           (magit-run-section-hook hook)
           (when (pair? header-sections)
             (insert "\n")
             ;; Make the first header into the parent of the rest.
             (when (pair? (cdr header-sections))
               (set! header-sections (nreverse header-sections))
               (let* ((1st-header (car header-sections))
                      (header-sections (cdr header-sections))
                      (header-parent (oref 1st-header parent)))
                 (oset header-parent children (list 1st-header))
                 (oset 1st-header children header-sections)
                 (oset 1st-header content (oref (car header-sections) start))
                 (oset 1st-header end (oref (car (last header-sections)) end))
                 (dolist (sub-header header-sections)
                   (oset sub-header parent 1st-header))
                 (magit-section-maybe-add-heading-map 1st-header)))))
         (lambda () (remove-hook magit-insert-section-hook fn #t)))))

    (define (magit-section--set-section-properties section)
      (let* ((start (oref section start))
             (end (oref section end))
             (children (oref section children))
             (keymap (oref section keymap))
             (keymap-value (%keymap-value keymap))
             (props (append (list 'magit-section section)
                            (if keymap-value
                                (list 'keymap keymap-value)
                                '()))))
        (if (pair? children)
            (save-excursion
              (goto-char (%pos start))
              (while-e (< (point) (%pos end))
                (let ((next (or (next-single-property-change
                                 (point) 'magit-section)
                                (%pos end))))
                  (unless (magit-section-at)
                    (add-text-properties (point) next props))
                  (goto-char next))))
            (add-text-properties (%pos start) (%pos end) props))))

    (define (magit-section-maybe-add-heading-map section)
      (when (magit-section-content-p section)
        (let ((start (oref section start))
              (map (%keymap-value (oref section keymap))))
          (put-text-property
           (%pos start)
           (magit--eol-position (%pos start))
           'keymap (if map
                       (make-composed-keymap
                        (list map magit-section-heading-map))
                       magit-section-heading-map)))))

    (define (magit-section-maybe-remove-heading-map section)
      (let ((start (oref section start))
            (content (oref section content))
            (end (oref section end))
            (keymap (oref section keymap)))
        (when (= (%pos content) (%pos end))
          (put-text-property (%pos start) (%pos end) 'keymap
                             (%keymap-value keymap)))))

    (define (magit-insert-child-count section)
      "Modify SECTION's heading to contain number of child sections.

If `magit-section-show-child-count' is non-nil and the SECTION
has children and its heading ends with \":\", then replace that
with \" (N)\", where N is the number of child sections.

This function is called by `magit-insert-section' after that has
evaluated its BODY.  Admittedly that's a bit of a hack."
      (let ((content (oref section content))
            (count 0))
        (cond
         ((not (and (magit-section-show-child-count)
                    (begin (set! content (oref section content))
                           (%magit-nonnil content))
                    (begin (set! count (length (oref section children)))
                           (> count 0)))))
         ((let ((c (char-before (- (%pos content) 1))))
            (and c (char=? c #\:)))
          (save-excursion
            (goto-char (- (%pos content) 2))
            (insert (magit--propertize-face (format " (%s)" count)
                                            'magit-section-child-count))
            (delete-char 1)))
         ((let ((c1 (char-before (- (%pos content) 4)))
                (c2 (char-before (- (%pos content) 3)))
                (c3 (char-before (- (%pos content) 2)))
                (c4 (char-before (- (%pos content) 1))))
            (and c1 c2 c3 c4
                 (char=? c1 #\space)
                 (char=? c2 #\()
                 (char=? c3 #\t)
                 (char=? c4 #\))))
          (save-excursion
            (goto-char (- (%pos content) 3))
            (delete-char 1)
            (insert (format "%s" count)))))))

    (define (magit-section--opportunistic-wash section)
      (when-let ((washer (oref section washer)))
        (oset section washer #f)
        (parameterize ((*inhibit-read-only* #t))
          (call-with-buffer-local
           'magit-insert-section--parent section
           (lambda ()
             (call-with-buffer-local
              'magit-insert-section--current section
              (lambda ()
                (save-excursion
                  (goto-char (oref section end))
                  (oset section content (point-marker))
                  (washer)
                  (oset section end (point-marker))))))))
        (set!magit-section-highlight-force-update #t)))

    ;;----------------------------------------------------------------
    ;; Highlight - `:1725'
    ;;----------------------------------------------------------------

    (define magit-section--refreshed-buffers '())
    ;; ^ `:1727'. A plain `defvar' - a buffer list, not a buffer-local.

    (define (magit-section-pre-command-hook)
      (when (and (or magit--context-menu-buffer (magit--context-menu-section))
                 (not (eq? (ignore-errors
                             (event-basic-type (aref (*this-command-keys*) 0)))
                           'mouse-3)))
        ;; This is the earliest opportunity to clean up after an aborted
        ;; context-menu because that neither causes the command that
        ;; created the menu to abort nor some abortion hook to be run.
        (magit-menu-highlight-point-section))
      (set! magit-section--refreshed-buffers '())
      (set!magit-section-pre-command-region-p (region-active-p))
      (set!magit-section-pre-command-section (magit-current-section))
      (set!magit-section-focused-sections #f))

    (define (magit-section-post-command-hook)
      (let ((window (selected-window)))
        ;; The command may have used `set-window-buffer' to change
        ;; the window's buffer without changing the current buffer.
        (when (eq? (current-buffer) (window-buffer window))
          (cursor-sensor-move-to-tangible window)
          (when (or magit--context-menu-buffer (magit--context-menu-section))
            (magit-menu-highlight-point-section))))
      (unless (memq (current-buffer) magit-section--refreshed-buffers)
        (magit-section-update-highlight))
      (set! magit-section--refreshed-buffers '()))

    (define (magit-section-deactivate-mark)
      (set!magit-section-highlight-force-update #t))

    (define (magit-section-update-highlight . force-arg)
      (let ((force (and (pair? force-arg) (car force-arg)))
            (section (magit-current-section))
            (focused (magit-focused-sections)))
        (cond
         ((or force
              (magit-section-highlight-force-update)
              (xor (magit-section-pre-command-region-p) (region-active-p))
              (not (eq? (magit-section-pre-command-section) section)))
          (parameterize ((*inhibit-read-only* #t))
            (call-with-buffer-local
             'deactivate-mark #f
             (lambda ()
               (let ((selection (magit-region-sections)))
                 (mapc delete-overlay (magit-section-highlight-overlays))
                 (mapc delete-overlay (magit-section-selection-overlays))
                 (set!magit-section-highlight-overlays '())
                 (set!magit-section-selection-overlays '())
                 (cond ((magit-section--maybe-enable-long-lines-shortcuts))
                       ((eq? section (magit-root-section)))
                       ((not (magit-section-highlight-current))
                        (when selection
                          (magit-section--highlight-selection selection)))
                       ((not selection)
                        (magit-section-highlight section))
                       (else
                        (mapc magit-section-highlight selection)
                        (magit-section--highlight-selection selection)))
                 (dolist (s (cl-union (magit-section-highlighted-sections)
                                      (or focused '())))
                   (when (slot-boundp s 'painted)
                     (magit-section-update-paint s focused)))
                 (restore-buffer-modified-p #f))))))
         ((and (eq? (magit-section-pre-command-section) section)
               (pair? (magit-section-selection-overlays))
               (region-active-p)
               (not (magit-region-sections)))
          (mapc delete-overlay (magit-section-selection-overlays))
          (set!magit-section-selection-overlays '())))
        (set!magit-section-highlight-force-update #f)
        (magit-section-maybe-paint-visibility-ellipses)))

    (cl-defgeneric magit-section-highlight (section))

    (cl-defmethod magit-section-highlight ((section magit-section))
      (let* ((start (oref section start))
             (content (oref section content))
             (end (oref section end))
             (children (oref section children))
             (headlight (oref section heading-highlight-face))
             (selective (magit-section-selective-highlight-p section)))
        (cond
         (selective
          (magit-section-highlight-range start (or content end) headlight)
          (cond ((pair? children)
                 (let ((child-start (oref (car children) start)))
                   (when (and content
                              (< (%pos content) (%pos child-start)))
                     (magit-section-highlight-range content child-start)))
                 (mapc magit-section-highlight children))
                ((and content (not (slot-boundp section 'painted)))
                 (magit-section-highlight-range content end))
                ;; Unfortunate kludge for delayed hunk refinement.
                ((magit-section--refine section))))
         (headlight
          (magit-section-highlight-range start (or content end) headlight)
          (when content
            (magit-section-highlight-range (if headlight content start) end)))
         (else (magit-section-highlight-range start end)))))

    (define (magit-section--highlight-selection selection)
      (when (magit-section-highlight-selection)
        (dolist (sibling selection)
          (let* ((start (oref sibling start))
                 (content (oref sibling content))
                 (end (oref sibling end))
                 (hsf (oref sibling heading-selection-face))
                 (ov (make-overlay start (or content end) #f #t)))
            (overlay-put ov 'font-lock-face
                         (or hsf
                             'magit-section-heading-selection))
            (overlay-put ov 'evaporate #t)
            (overlay-put ov 'priority (cons #f 9))
            ;; `push' is symbol-only in `syntax-macros.scm'; this is
            ;; the setter call, not `set!' on the accessor's name.
            (set!magit-section-selection-overlays
             (cons ov (magit-section-selection-overlays)))
            ov))))

    (define (magit-section-highlight-range start end . face-arg)
      (let* ((face (and (pair? face-arg) (car face-arg)))
             (ov (make-overlay start end #f #t)))
        (overlay-put ov 'font-lock-face (or face 'magit-section-highlight))
        (overlay-put ov 'evaporate #t)
        (set!magit-section-highlight-overlays
         (cons ov (magit-section-highlight-overlays)))
        ov))

    (define (magit-section-selective-highlight-p section . as-child-arg)
      (or (oref section selective-highlight)
          (and (and (pair? as-child-arg) (car as-child-arg))
               (oref section heading-highlight-face))
          (slot-boundp section 'painted)
          (let ((children (oref section children)))
            (and (pair? children)
                 (magit-section-selective-highlight-p (car children) #t)))))

    ;;----------------------------------------------------------------
    ;; Paint - `:1852'
    ;;----------------------------------------------------------------

    (define (magit-section-update-paint section focused-sections)
      (letrec ((paint (lambda (highlight)
                        (with-silent-modifications
                          (save-excursion
                            (goto-char (oref section start))
                            (magit-section-paint section highlight)))))
               (unregister (lambda ()
                             (set!magit-section-highlighted-sections
                              (delq section
                                    (magit-section-highlighted-sections))))))
        (if (magit-section-hidden section)
            ;; If the section is highlighted but unfocused, it remains
            ;; highlighted, but `magit-section--opportunistic-paint' via
            ;; `magit-section-show' will unhighlight on expansion, and
            ;; before then (or if a refresh occurs first) it doesn't
            ;; matter.
            (unregister)
            (let ((focused (memq section focused-sections))
                  (painted (oref section painted)))
              (cond
               ((and focused (or (not painted) (eq? painted 'plain)))
                (paint #t)
                (unless (memq section (magit-section-highlighted-sections))
                  (set!magit-section-highlighted-sections
                   (cons section (magit-section-highlighted-sections)))))
               ((and focused (eq? painted 'highlight))
                (unless (memq section (magit-section-highlighted-sections))
                  (set!magit-section-highlighted-sections
                   (cons section (magit-section-highlighted-sections)))))
               ((and (not focused) (or (not painted) (eq? painted 'highlight)))
                (paint #f)
                (unregister))
               ((and (not focused) (eq? painted 'plain))
                (unregister)))))))

    (cl-defgeneric magit-section-paint (section highlight))

    (cl-defmethod magit-section-paint ((section magit-section) _highlight)
      (error "Slot `paint' bound but `magit-section-paint' not implemented for `%s'"
             (eieio-object-class-name section)))

    (define (magit-section--opportunistic-paint section)
      (when (and (not (oref section hidden))
                 (slot-boundp section 'painted))
        (if (magit--refreshing-buffer-p)
            ;; Defer to `magit-section-update-highlight'.
            (unless (oref section painted)
              (unless (memq section (magit-section-highlighted-sections))
                (set!magit-section-highlighted-sections
                 (cons section (magit-section-highlighted-sections)))))
            (magit-section-update-paint section (magit-focused-sections)))))

    (cl-defgeneric magit-section--refine (section))

    (cl-defmethod magit-section--refine ((_section magit-section))
      #f)

    ;;----------------------------------------------------------------
    ;; Long Lines - `:1897'
    ;;----------------------------------------------------------------

    (define magit-show-long-lines-warning #t)
    ;; ^ `:1899': "Whether to warn about long lines." A plain `defvar',
    ;; set by the function below.

    (define %long-line-optimizations-p #f)
    ;; ^ Emacs 30's `long-line-optimizations-p' (`xdisp.c') answers
    ;; whether redisplay enabled the long-line shortcuts. This tree's
    ;; renderer has no such optimizations, so the answer is the constant
    ;; `nil' - a named gap, kept behind a binding so the function below
    ;; keeps the C's shape.

    (define %long-line-threshold #f)
    ;; ^ Emacs 30's `long-line-threshold' (`xdisp.c'), read by the
    ;; warning text below. Not a user option in this tree for the same
    ;; reason.

    (define (magit-section--maybe-enable-long-lines-shortcuts)
      (and %long-line-optimizations-p
           (prog1 #t
             (message "Enabling long lines shortcuts in %S" (current-buffer))
             (kill-local-variable 'redisplay-highlight-region-function)
             (kill-local-variable 'redisplay-unhighlight-region-function)
             (set-buffer-local-value! (current-buffer) 'magit-diff-fontify-hunk #f)
             (set-buffer-local-value! (current-buffer) 'magit-diff-refine-hunk #f)
             (when (magit-show-long-lines-warning)
               (set! magit-show-long-lines-warning #f)
               (display-warning 'magit (format "\
Emacs has enabled redisplay shortcuts
in this buffer because there are lines whose length go beyond
`long-line-threshold' (%s characters).

Additionally several potentially costly Magit features (such as
section highlighting) have been disabled.  These features remain
disabled, even once there no longer are any long lines in this
buffer.  To enable them again, kill and recreate the buffer.

This message won't be shown for this session again.  To disable
it for all future sessions, set `magit-show-long-lines-warning'
to nil." %long-line-threshold) ':warning)))))

    ;;----------------------------------------------------------------
    ;; Successor - `:1926'
    ;;----------------------------------------------------------------

    (cl-defgeneric magit-section-get-relative-position (section))

    (cl-defmethod magit-section-get-relative-position ((section magit-section))
      (let ((start (oref section start))
            (point (magit-point)))
        (list (- (line-number-at-pos point)
                 (line-number-at-pos (%pos start)))
              (- point (pos-bol)))))

    (cl-defgeneric magit-section-goto-successor ())

    (cl-defmethod magit-section-goto-successor ((section magit-section)
                                                line char &optional _arg)
      (or (magit-section-goto-successor--same section line char)
          (magit-section-goto-successor--related section)))

    (define (magit-section-goto-successor--same section line char)
      (let ((ident (magit-section-ident section)))
        (and-let ((found (magit-get-section ident)))
          (let ((start (oref found start)))
            (goto-char start)
            (unless (eq? found (magit-root-section))
              (ignore-errors
                (forward-line line)
                (forward-char char))
              (unless (eq? (magit-current-section) found)
                (goto-char start)))
            #t))))

    (define (magit-section-goto-successor--related section)
      (and-let ((found (magit-section-goto-successor--related-1 section)))
        (goto-char (if (eq? (oref found type) 'button)
                       (point-min)
                       (oref found start)))))

    (define (magit-section-goto-successor--related-1 section)
      (or (let ((swapped (pcase (oref section type)
                           ('staged 'unstaged)
                           ('unstaged 'staged)
                           ('unpushed 'unpulled)
                           ('unpulled 'unpushed)
                           (_ #f))))
            (and swapped
                 (magit-get-section (list (cons swapped #f)
                                          (list 'status)))))
          (let ((sibs (magit-section-siblings section 'next)))
            (and (pair? sibs)
                 (magit-get-section (magit-section-ident (car sibs)))))
          (let ((sibs (magit-section-siblings section 'prev)))
            (and (pair? sibs)
                 (magit-get-section (magit-section-ident (car sibs)))))
          (let ((parent (oref section parent)))
            (and parent
                 (or (magit-get-section (magit-section-ident parent))
                     (magit-section-goto-successor--related-1 parent))))))

    ;;----------------------------------------------------------------
    ;; Region - `:1978'
    ;;----------------------------------------------------------------

    (define-magit-local magit-section--region-overlays '())
    ;; ^ `:1980'.

    (define (magit-section--delete-region-overlays)
      (mapc delete-overlay (magit-section--region-overlays))
      (set!magit-section--region-overlays '()))

    (define (magit-section--highlight-region start end window rol)
      (magit-section--delete-region-overlays)
      (if (and (magit-section-highlight-selection)
               (not (magit-section-keep-region-overlay))
               (or (magit-region-sections)
                   (run-hook-with-args-until-success
                    magit-region-highlight-hook
                    (magit-current-section)))
               (not (= (line-number-at-pos start)
                       (line-number-at-pos end))))
          (funcall redisplay-unhighlight-region-function rol)
          (funcall redisplay-highlight-region-function
                   start end window rol)))

    (define (magit-section--unhighlight-region rol)
      (magit-section--delete-region-overlays)
      (funcall redisplay-unhighlight-region-function rol))

    (define-custom magit-region-highlight-hook '()
      ;; GNU Magit's `magit-region-highlight-hook`
      ;; (`magit-mode.el:278'), read here: the functions run until one
      ;; answers non-nil, and region highlighting falls back to Emacs's
      ;; own when none does. **Placement departure**: Emacs defines this
      ;; option in magit-mode.el; this library is the only user and
      ;; magit-mode is not ported, so it lives beside its reader. The
      ;; C's default is `(magit-diff-update-hunk-region)', a function of
      ;; magit-diff.el, which is not ported either, so the default is
      ;; the empty hook until that library installs its entry.
      "Functions used to highlight the region.

Each function is run with the current section as only argument
until one of them returns non-nil.  If all functions return nil,
then fall back to regular region highlighting."
      :package-version '(magit . "2.1.0")
      :group 'magit-section
      :type 'hook)

    ;;----------------------------------------------------------------
    ;; Visibility - `:2005'
    ;;----------------------------------------------------------------

    (define-magit-local magit-section-visibility-cache '())
    ;; ^ `:2007': "Cached visibility of sections."
    (put 'magit-section-visibility-cache 'permanent-local #t)

    (define (magit-section-cached-visibility section)
      "Return the visibility cached for SECTION.
When `magit-section-preserve-visibility' is nil, return nil."
      (and (magit-section-preserve-visibility)
           ;; `magit-restore-section-visibility-cache' can have stored
           ;; Elisp's nil, which is `#f' here - and `assoc' over that
           ;; raises rather than answering nil.
           (let ((cell (assoc (magit-section-ident section)
                              (or (magit-section-visibility-cache) '()))))
             (and (pair? cell) (cdr cell)))))

    (magit-section-set-visibility-hook
     (list magit-section-cached-visibility))
    ;; ^ The C's defvar default (`:130'): "Hook used to set the initial
    ;; visibility of a section. ..." It is installed here, where the
    ;; function it names is first defined.

    (define (magit-section--cache-visibility . section-arg)
      ;; Emacs: `(cl-defun magit-section-cache-visibility ...)' - a
      ;; *function* with the same name as the defcustom
      ;; `magit-section-cache-visibility`. A Lisp-1 cannot have both, so
      ;; the function is `--`-prefixed and the option keeps the name
      ;; users write. magit-mode.el `let`-binds the option, which a port
      ;; of it spells as a `parameterize` of the parameter.
      "Cache SECTION's current visibility."
      (let* ((section (or (and (pair? section-arg) (car section-arg))
                          (magit-insert-section--current)))
             (ident (magit-section-ident section))
             (cache (or (magit-section-visibility-cache) '()))
             (value (if (oref section hidden) 'hide 'show))
             (cell (assoc ident cache)))
        (if (pair? cell)
            (set-cdr! cell value)
            (set!magit-section-visibility-cache
             (cons (cons ident value) cache)))
        value))

    (define (magit-section-maybe-cache-visibility . section-arg)
      (let ((section (or (and (pair? section-arg) (car section-arg))
                         (magit-insert-section--current))))
        (when (or (eq? (magit-section-cache-visibility) #t)
                  (memq (oref section type)
                        (magit-section-cache-visibility)))
          (magit-section--cache-visibility section))))

    (define (magit-section-visibility-indicator)
      (if (display-graphic-p)
          (car (magit-section-visibility-indicators))
          (cadr (magit-section-visibility-indicators))))

    (define (magit-section-maybe-update-visibility-indicator section)
      (when-let* ((indicator (magit-section-visibility-indicator))
                  (_ (magit-section-content-p section)))
        (let* ((beg (oref section start))
               (eoh (magit--eol-position (%pos beg)))
               (kind (cond ((symbol? (car indicator)) 'fringe)
                           ((char? (car indicator)) 'margin)
                           ((string? (car indicator)) 'ellipsis)
                           (else #f)))
               (indicator (if (or (oref section hidden)
                                  (eq? kind 'ellipsis))
                              (car indicator)
                              (cdr indicator))))
          (pcase kind
            ((or 'fringe 'margin)
             (let ((ov (magit--overlay-at beg 'magit-vis-indicator kind)))
               (unless ov
                 (set! ov (make-overlay beg eoh #f #t))
                 (overlay-put ov 'evaporate #t)
                 (overlay-put ov 'magit-vis-indicator kind))
               (overlay-put
                ov 'before-string
                (pcase kind
                  ('fringe
                   (propertize "fringe" 'display
                               (list 'left-fringe indicator 'fringe)))
                  ('margin
                   (propertize "margin" 'display
                               (list (list 'margin 'left-margin)
                                     (propertize (string indicator)
                                                 'face 'magit-left-margin))))))))
            ('ellipsis
             (let ((ov (magit--overlay-at (- eoh 1) 'magit-vis-indicator 'eoh)))
               (cond ((oref section hidden)
                      (unless ov
                        (set! ov (make-overlay (- eoh 1) eoh))
                        (overlay-put ov 'evaporate #t)
                        (overlay-put ov 'magit-vis-indicator 'eoh))
                      (overlay-put ov 'after-string indicator))
                     (ov
                      (delete-overlay ov)))))))))

    (define-magit-local magit--ellipses-sections '())
    ;; ^ `:2079'.

    (define (magit-section-maybe-paint-visibility-ellipses)
      ;; This is needed because we hide the body instead of "the body
      ;; except the final newline and additionally the newline before
      ;; the body"; otherwise we could use `buffer-invisibility-spec'.
      (when-let* ((indicator (car (magit-section-visibility-indicator)))
                  (_ (string? indicator)))
        (let* ((sections (append (magit--ellipses-sections)
                                 (begin
                                   (set!magit--ellipses-sections
                                    (or (magit-region-sections)
                                        (list (magit-current-section))))
                                   (magit--ellipses-sections))))
               (beg (mapcar (lambda (s) (%pos (oref s start))) sections))
               (end (mapcar (lambda (s) (%pos (oref s end))) sections)))
          (when (region-active-p)
            ;; This ensures that the region face is removed from ellipses
            ;; when the region becomes inactive, but fails to ensure that
            ;; all ellipses within the active region use the region face,
            ;; because the respective overlay has not yet been updated at
            ;; this time.  The magit-selection face is always applied.
            (push (region-beginning) beg)
            (push (region-end) end))
          (set! beg (apply min beg))
          (set! end (apply max end))
          (dolist (ov (overlays-in beg end))
            (when (eq? (overlay-get ov 'magit-vis-indicator) 'eoh)
              (overlay-put
               ov 'after-string
               (propertize
                indicator 'font-lock-face
                (let ((pos (overlay-start ov)))
                  (delq #f (nconc (mapcar (lambda (o) (overlay-get o 'font-lock-face))
                                          (overlays-at pos))
                                  (list (get-char-property
                                         pos 'font-lock-face))))))))))))

    (define (magit-section-maybe-remove-visibility-indicator section)
      (when (and (magit-section-visibility-indicator)
                 (= (%pos (oref section content))
                    (%pos (oref section end))))
        (dolist (o (overlays-in (%pos (oref section start))
                                (+ 1 (magit--eol-position
                                     (%pos (oref section start))))))
          (when (overlay-get o 'magit-vis-indicator)
            (delete-overlay o)))))

    (define-magit-local magit-section--opened-sections '())
    ;; ^ `:2124'.

    (define *isearch-range-invisible-function* (make-parameter #f))
    ;; ^ A seam for `isearch.el`'s `isearch-range-invisible`
    ;; (`isearch.el:3877`), which this tree's isearch does not carry:
    ;; its invisibility filter (`search-invisible',
    ;; `isearch-filter-predicate', `isearch-range-invisible',
    ;; `isearch-close-unnecessary-overlays') was never ported, and the
    ;; renderer's `invisible' handling is the newer, separate one. A
    ;; port of that filter installs the function here; until then no
    ;; text is invisible to isearch, which is what the tree's isearch
    ;; answers anyway.


    (define (magit-section--open-temporarily beg end)
      (save-excursion
        (goto-char beg)
        (let ((section (magit-current-section)))
          (while-e section
            (let ((content (oref section content)))
              (cond ((and (magit-section-hidden section)
                          (<= (%pos (or content (oref section start)))
                              beg
                              (%pos (oref section end))))
                     (when content
                       (magit-section-show section)
                       (set!magit-section--opened-sections
                        (cons section (magit-section--opened-sections))))
                     (set! section (oref section parent)))
                    (else (set! section #f)))))))
      (or (eq? (search-invisible) #t)
          (not (and *isearch-range-invisible-function*
                    ((*isearch-range-invisible-function*) beg end)))))

    (define-advice isearch-clean-overlays (:around (fn) magit-mode)
      ;; The C's advice, verbatim; `isearch-clean-overlays` is not
      ;; ported, so nadvice holds it pending (see the file header).
      (if (derived-mode-p 'magit-mode)
          (let ((pos (point)))
            (dolist (section magit-section--opened-sections)
              (unless (<= (%pos (oref section content))
                          pos
                          (%pos (oref section end)))
                (magit-section-hide section)))
            (set!magit-section--opened-sections '()))
          (funcall fn)))

    (define (magit-section-reveal section)
      (while-e section
        (when (oref section hidden)
          (magit-section-show section))
        (set! section (oref section parent))))

    ;;----------------------------------------------------------------
    ;; Utilities - `:2159'
    ;;----------------------------------------------------------------

    (cl-defun magit-section-selected-p (section &optional (selection #f sselection))
      (and (not (eq? section (magit-root-section)))
           (or (eq? section (magit-current-section))
               (memq section (if sselection
                                 selection
                                 (begin (set! selection (magit-region-sections))
                                        selection)))
               (let ((parent (oref section parent)))
                 (and parent
                      (magit-section-selected-p parent selection))))))

    (define (magit-section-parent-value section)
      (let ((parent (oref section parent)))
        (and parent (oref parent value))))

    (define (magit-section-siblings section . direction-arg)
      "Return a list of the sibling sections of SECTION.

If optional DIRECTION is `prev', then return siblings that come
before SECTION.  If it is `next', then return siblings that come
after SECTION.  For all other values, return all siblings
excluding SECTION itself."
      (let ((direction (and (pair? direction-arg) (car direction-arg))))
        (let ((parent (oref section parent)))
          (and-let* ((siblings (and parent (oref parent children))))
            (pcase direction
              ('prev (let ((m (member section (reverse siblings))))
                       (and (pair? m) (cdr m))))
              ('next (let ((m (member section siblings)))
                       (and (pair? m) (cdr m))))
              (_ (remq section siblings)))))))

    (define (magit-focused-sections)
      "Return a list of the selected sections and all their descendants.
If no sections are selected return a list of the current section and
its descendants, except if that is the root section, in which case
return nil."
      (or (magit-section-focused-sections)
          (begin
            (set!magit-section-focused-sections
             (let ((current (magit-current-section)))
               (and (not (eq? current (magit-root-section)))
                    (let ((sections '()))
                      (letrec ((collect (lambda (section)
                                          (mapc collect (oref section children))
                                          (push section sections))))
                        (mapc collect
                              (or (magit-region-sections) (list current))))
                      sections))))
            (magit-section-focused-sections))))

    (define (magit-region-values . args)
      "Return a list of the values of the selected sections.

Return the values that themselves would be returned by
`magit-region-sections' (which see)."
      (mapcar (lambda (section) (oref section value))
              (apply magit-region-sections args)))

    (define (magit-region-sections . args)
      "Return a list of the selected sections.

When the region is active and constitutes a valid section
selection, then return a list of all selected sections.  This is
the case when the region begins in the heading of a section and
ends in the heading of the same section or in that of a sibling
section.  If optional MULTIPLE is non-nil, then the region cannot
begin and end in the same section.

When the selection is not valid, then return nil.  In this case,
most commands that can act on the selected sections will instead
act on the section at point.

When the region looks like it would in any other buffer then
the selection is invalid.  When the selection is valid then the
region uses the `magit-section-highlight' face.

If optional CONDITION is non-nil, then the selection not only
has to be valid; all selected sections additionally have to match
CONDITION, or nil is returned.  See `magit-section-match' for the
forms CONDITION can take."
      (let ((condition (and (pair? args) (car args)))
            (multiple (and (pair? args) (pair? (cdr args)) (cadr args))))
        (and (region-active-p)
             (let* ((rbeg (region-beginning))
                    (rend (region-end))
                    (sbeg (magit-section-at rbeg))
                    (send (magit-section-at rend)))
               ;; It should be possible to select a single section using
               ;; `set-mark-command', so don't use `use-region-p' above.
               ;; We still have to prevent the selection overlay from
               ;; being flashed when clicking inside a section, which
               ;; the first condition accomplishes:
               (and (or (not (eq? (*this-command*) mouse-drag-region))
                        (> rend rbeg))
                    send
                    (not (eq? send (magit-root-section)))
                    (not (and (eq? send sbeg)
                              (or multiple
                                  (> rend rbeg))))
                    (let ((siblings (cons sbeg (magit-section-siblings sbeg 'next)))
                          (sections '()))
                      (and (memq send siblings)
                           (magit-section-position-in-heading-p sbeg rbeg)
                           (magit-section-position-in-heading-p send rend)
                           (begin
                             (while-e (pair? siblings)
                               (push (car siblings) sections)
                               (when (eq? (pop siblings) send)
                                 (set! siblings #f)))
                             (set! sections (nreverse sections))
                             (and (or (not condition)
                                      (all (lambda (section)
                                             (magit-section-match condition section))
                                           sections))
                                  sections)))))))))

    (define (magit-map-sections function . section-arg)
      "Apply FUNCTION to all sections for side effects only, depth first.
If optional SECTION is non-nil, only map over that section and
its descendants, otherwise map over all sections in the current
buffer, ending with `magit-root-section'."
      (let ((section (or (and (pair? section-arg) (car section-arg))
                         (magit-root-section))))
        (mapc (lambda (child) (magit-map-sections function child))
              (oref section children))
        (funcall function section)))

    (define (magit-section-position-in-heading-p . args)
      "Return t if POSITION is inside the heading of SECTION.
POSITION defaults to point and SECTION defaults to the
current section."
      (let ((section (and (pair? args) (car args)))
            (pos (and (pair? args) (pair? (cdr args)) (cadr args))))
        (unless section
          (set! section (magit-current-section)))
        (unless pos
          (set! pos (point)))
        (ignore-errors                  ; Allow navigating broken sections.
          (and section
               (>= (%pos pos) (%pos (oref section start)))
               (< (%pos pos) (%pos (or (oref section content)
                                       (oref section end))))
               #t))))

    (define (magit-section-internal-region-p . section-arg)
      "Return t if the region is active and inside SECTION's body.
If optional SECTION is nil, use the current section."
      (let ((section (and (pair? section-arg) (car section-arg))))
        (and (region-active-p)
             (or section (set! section (magit-current-section)))
             (let ((beg (magit-section-at (region-beginning))))
               (and (eq? beg (magit-section-at (region-end)))
                    (eq? beg section)))
             (not (or (magit-section-position-in-heading-p
                       section (region-beginning))
                      (magit-section-position-in-heading-p
                       section (region-end))))
             #t)))

    (define (magit-wash-sequence function)
      "Repeatedly call FUNCTION until it returns nil or eob is reached.
FUNCTION has to move point forward or return nil."
      (while-e (and (not (eobp)) (funcall function))))

    (define (magit-add-section-hook hook function . args)
      "Add to the value of section hook HOOK the function FUNCTION.

Add FUNCTION at the beginning of the hook list unless optional
APPEND is non-nil, in which case FUNCTION is added at the end.
If FUNCTION already is a member, then move it to the new location.

If optional AT is non-nil and a member of the hook list, then
add FUNCTION next to that instead.  Add before or after AT, or
replace AT with FUNCTION depending on APPEND.  If APPEND is the
symbol `replace', then replace AT with FUNCTION.  For any other
non-nil value place FUNCTION right after AT.  If nil, then place
FUNCTION right before AT.  If FUNCTION already is a member of the
list but AT is not, then leave FUNCTION where ever it already is.

If optional LOCAL is non-nil, then modify the hook's buffer-local
value rather than its global value.  This makes the hook local by
copying the default value.  That copy is then modified.

HOOK should be a symbol.  If HOOK is void, it is first set to nil.
HOOK's value must not be a single hook function.  FUNCTION should
be a function that takes no arguments and inserts one or multiple
sections at point, moving point forward.  FUNCTION may choose not
to insert its section(s), when doing so would not make sense.  It
should not be abused for other side-effects.  To remove FUNCTION
again use `remove-hook'."

      ;; **HOOK is a parameter here.** Emacs names the hook with a
      ;; symbol and reads the variable's value; a Scheme binding cannot
      ;; be reached from a symbol, so the parameter object is taken, and
      ;; a registered symbol is accepted for a caller that has one (see
      ;; `%hook-parameter').
      ;; The C's `(unless (boundp hook) (error ...))' and
      ;; `(unless (default-boundp hook) (set-default hook nil))' have no
      ;; counterpart: a hook here is a parameter, which is always bound.
      (let ((hook-param (%hook-parameter hook)))
        (unless hook-param
          (error "Cannot add function to undefined hook variable ~a" hook))
        (let* ((at (if (pair? args) (car args) #f))
               (append (if (and (pair? args) (pair? (cdr args))) (cadr args) #f))
               (local (if (and (pair? args) (pair? (cdr args))
                               (pair? (cddr args)))
                          (car (cddr args))
                          #f))
               (buffer (current-buffer))
               (local-bound (and local buffer
                                 (local-variable-p hook-param buffer)))
               (value (if local
                          (if local-bound
                              (buffer-local-value buffer hook-param)
                              (copy-sequence (hook-param)))
                          (hook-param)))
               (value (cond ((not value) '())
                            ((procedure? value) (list value))
                            (else value))))
          (if at
              (let ((cell (member at value)))
                (when (pair? cell)
                  (set! value (delq function value))
                  (cond ((eq? append 'replace)
                         (set-car! cell function))
                        (append
                         (set-cdr! cell (cons function (cdr cell))))
                        (else
                         (set-cdr! cell (cons (car cell) (cdr cell)))
                         (set-car! cell function)))))
              (set! value (delq function value)))
          (unless (member function value)
            (set! value (if append
                            (append value (list function))
                            (cons function value))))
          (when (eq? append 'replace)
            (set! value (delq at value)))
          (if local
              (set-buffer-local-value! buffer hook-param value)
              (hook-param value)))))

    (define-magit-local magit-disabled-section-inserters '())
    ;; ^ `:2372'.

    (define (magit-disable-section-inserter fn)
      "Disable the section inserter FN in the current repository.
It is only intended for use in \".dir-locals.el\" and
\".dir-locals-2.el\".  Also see info node `(magit)Per-Repository
Configuration'."
      (unless (memq fn (magit-disabled-section-inserters))
        (set!magit-disabled-section-inserters
         (cons fn (magit-disabled-section-inserters))))
      (magit-disabled-section-inserters))

    (put 'magit-disable-section-inserter 'safe-local-eval-function #t)

    (define (magit-run-section-hook hook . args)
      "Run HOOK with ARGS, warning about invalid entries."
      (let* ((hook-param (%hook-parameter hook))
             (hook-name (%section-hook-name hook-param))
             (entries (and hook-param (hook-param))))
        (unless hook-param
          (error "Void variable: ~a" hook))
        (unless (list? entries)
          (set! entries (list entries)))
        (let ((invalid (seq-remove procedure? entries)))
          (when (pair? invalid)
            (message "`%s' contains entries that are no longer valid.
%s\nUsing standard value instead.  Please re-configure hook variable."
                     hook-name
                     (mapconcat (lambda (entry) (format "  `%s'" entry))
                                invalid "\n"))
            (sit-for 5)
            ;; Emacs: `(eval (car (get hook 'standard-value)))'. A
            ;; `standard-value` recorded by this tree's custom system is
            ;; a *thunk*; an Elisp-shaped list is not, and neither is a
            ;; plain value. Read whichever is there.
            (let ((sv (get (if (symbol? hook) hook hook-name)
                           'standard-value)))
              (set! entries
                    (cond ((not sv) '())
                          ((procedure? (car sv)) ((car sv)))
                          (else (car sv)))))))
        (dolist (entry entries)
          (let ((*magit--current-section-hook*
                 (cons (list hook-name entry)
                       (*magit--current-section-hook*))))
            (unless (memq entry (magit-disabled-section-inserters))
              ;; Emacs's `(if (bound-and-true-p magit-refresh-verbose)
              ;; ...benchmark...)` branch needs `benchmark.el`, which is
              ;; not ported; the plain call is the other arm.
              (apply entry args))))))

    (cl-defun magit--overlay-at (pos prop &optional (val #f sval) testfn)
      (cl-find-if (lambda (o)
                    (let ((p (overlay-properties o)))
                      (and (plist-member p prop)
                           (or (not sval)
                               (funcall (or testfn eqv?)
                                        (plist-get p prop)
                                        val)))))
                  (overlays-at pos #t)))

    (define (magit-face-property-all face string)
      "Return non-nil if FACE is present in all of STRING."
      (catch 'missing
        (lambda ()
          (let ((pos 0))
            (while-e (begin
                     (set! pos (next-single-property-change
                                pos 'font-lock-face string))
                     pos)
              (let ((val (get-text-property pos 'font-lock-face string)))
                (unless (if (pair? val)
                            (memq face val)
                            (eq? face val))
                  (throw 'missing #f))))
            (not pos)))
        (lambda (key . vals) (car vals))))

    (define (magit--add-face-text-property beg end face . args)
      "Like `add-face-text-property' but for `font-lock-face'.
If optional ADOPT-FACE, then replace `face' with `font-lock-face'
first.  The latter is a hack, which is likely to be removed again."
      ;; `append' is a local in the C and a procedure here: Lisp-1, so
      ;; the local is APPEND-P (DEPARTURES.md's rename class).
      (let ((append-p (if (pair? args) (car args) #f))
            (object (if (and (pair? args) (pair? (cdr args)))
                        (cadr args)
                        #f))
            (adopt-face (if (and (pair? args) (pair? (cdr args))
                                 (pair? (cddr args)))
                            (car (cddr args))
                            #f)))
        (when (string? object)
          (unless beg (set! beg 0))
          (unless end (set! end (string-length object))))
        (when adopt-face
          (let ((beg beg)
                (end end))
            (while-e (< beg end)
              (let ((pos (next-single-property-change beg 'face object end))
                    (val (get-text-property beg 'face object)))
                ;; We simply assume font-lock-face is not also set.
                (put-text-property beg pos 'font-lock-face val object)
                (remove-list-of-text-properties beg pos '(face) object)
                (set! beg pos)))))
        (while-e (< beg end)
          (let* ((pos (next-single-property-change
                       beg 'font-lock-face object end))
                 (val (get-text-property beg 'font-lock-face object))
                 (val (ensure-list val)))
            (put-text-property beg pos 'font-lock-face
                               (if append-p
                                   (append val (list face))
                                   (cons face val))
                               object)
            (set! beg pos)))
        object))

    (define (magit--propertize-face string face)
      (propertize string 'face face 'font-lock-face face))

    (define (magit--put-face beg end face string)
      (put-text-property beg end 'face face string)
      (put-text-property beg end 'font-lock-face face string))

    (define (magit--bolp pos)
      "Return t if POS is at the beginning of a line.
This is like moving to POS and then calling `bolp'."
      (save-excursion (goto-char pos) (bolp)))

    (define (magit--eolp pos)
      "Return t if POS is at the end of a line.
This is like moving to POS and then calling `eolp'."
      ;; The C calls `bolp' here, not `eolp' - upstream's bug, kept
      ;; faithfully (magit-section.el:2474).
      (save-excursion (goto-char pos) (bolp)))

    (define (magit--bol-position pos)
      "Return the position at the beginning of the line containing POS.
This is like moving to POS and then calling `pos-bol'."
      (save-excursion (goto-char pos) (pos-bol)))

    (define (magit--eol-position pos)
      "Return the position at the end of the line containing POS.
This is like moving to POS and then calling `pos-eol'."
      (save-excursion (goto-char pos) (pos-eol)))

    ;;----------------------------------------------------------------
    ;; Imenu Support - `:2486'
    ;;----------------------------------------------------------------

    (define-magit-local magit--imenu-group-types #f)
    (define-magit-local magit--imenu-item-types #f)
    ;; ^ `:2488'-`:2489'.

    (define (magit--imenu-create-index)
      ;; If `which-function-mode' is active, then the create-index
      ;; function is called at the time the major-mode is being enabled.
      ;; Modes that derive from `magit-mode' have not populated the
      ;; buffer at that time yet, so we have to abort.
      (and (magit-root-section)
           (or (magit--imenu-group-types)
               (magit--imenu-item-types))
           (let ((index
                  (mapcan
                   (lambda (section)
                     (cond
                      ((magit--imenu-group-types)
                       (and (if (eq? (car-safe (magit--imenu-group-types)) 'not)
                                (not (magit-section-match
                                      (cdr (magit--imenu-group-types))
                                      section))
                                (magit-section-match
                                 (magit--imenu-group-types)
                                 section))
                            (and-let ((children (oref section children)))
                              (and (pair? children)
                                   (list
                                    (cons (magit--imenu-index-name section)
                                          (mapcar
                                           (lambda (child)
                                             (cons (magit--imenu-index-name child)
                                                   (oref child start)))
                                           children)))))))
                      ((magit--imenu-item-types)
                       (and (magit-section-match
                             (magit--imenu-item-types) section)
                            (list (cons (magit--imenu-index-name section)
                                        (oref section start)))))
                      (else #f)))
                   (oref (magit-root-section) children))))
             (if (and (magit--imenu-group-types)
                      (symbol? (magit--imenu-group-types)))
                 (and (pair? index) (cdar index))
                 index))))

    (define (magit--imenu-index-name section)
      (let ((heading (buffer-substring-no-properties
                      (%pos (oref section start))
                      (- (%pos (or (oref section content)
                                   (oref section end)))
                         1))))
        (save-match-data
          (cond
           ((and (magit-section-match #(commit logbuf) section)
                 (string-match "[^ ]+\\([ *|]*\\).+" heading))
            (replace-match " " #t #t heading 1))
           ((magit-section-match
             (list #(branch local branchbuf)
                   #(tag tags branchbuf))
             section)
            (oref section value))
           ((magit-section-match #(branch remote branchbuf) section)
            (concat (oref (oref section parent) value) "/"
                    (oref section value)))
           ((string-match " ([0-9]+)\\'" heading)
            (substring heading 0 (match-beginning 0)))
           (else heading)))))

    (define (magit--imenu-goto-function _name position . _rest)
      "Go to the section at POSITION.
Make sure it is visible, by showing its ancestors where
necessary.  For use as `imenu-default-goto-function' in
`magit-mode' buffers."
      (goto-char position)
      (let loop ((section (oref (magit-current-section) parent)))
        (when section
          (when (oref section hidden)
            (magit-section-show section))
          (loop (oref section parent)))))

    ;;----------------------------------------------------------------
    ;; Bookmark support - `:2554'
    ;;----------------------------------------------------------------

    (cl-defgeneric magit-bookmark-get-filename ()
      (or (buffer-file-name) (buffer-name)))

    (cl-defgeneric magit-bookmark--store-buffer-values (bookmark mode)
      "Set MODE-specific properties in BOOKMARK.
For each variable specified by MODE's `magit-bookmark-variables' property,
store its buffer-local value in BOOKMARK, using the variable symbol as the
property name.")

    (cl-defgeneric magit-bookmark--get-child-value (section)
      (oref section value))

    (cl-defgeneric magit-bookmark-get-buffer-create (bookmark mode))

    (cl-defgeneric magit-bookmark-name ()
      "Return name for bookmark to current buffer."
      (format "%s%s"
              (%substring (symbol-name (major-mode)) 0 -5)
              (if-let ((vars (get (major-mode) 'magit-bookmark-variables)))
                  (mapcan (lambda (var)
                            (ensure-list
                             (buffer-local-value (current-buffer) var #f)))
                          vars)
                  "")))

    (define (magit--make-bookmark)
      "Create a bookmark for the current Magit buffer.
Input values are the major-mode's `magit-bookmark-name' method,
and the buffer-local values of the variables referenced in its
`magit-bookmark-variables' property."
      ;; Emacs's `plist-member' test: a mode with the property present
      ;; and empty (`magit-status-mode') is bookmarkable, one without it
      ;; is not. `put` stores the empty list as `()` so the entry is
      ;; visible in `symbol-plist`, as Emacs's nil-valued plist entry is.
      (if (plist-member (symbol-plist (major-mode))
                        'magit-bookmark-variables)
          (let ((bookmark (cons #f (bookmark-make-record-default 'no-file))))
            (bookmark-prop-set bookmark 'handler magit--handle-bookmark)
            (bookmark-prop-set bookmark 'mode (major-mode))
            (bookmark-prop-set bookmark 'filename
                               (magit-bookmark-get-filename))
            ;; Default(s) suggested to the user when naming the bookmark.
            (bookmark-prop-set bookmark 'defaults (list (magit-bookmark-name)))
            (magit-bookmark--store-buffer-values bookmark)
            (bookmark-prop-set
             bookmark 'magit-hidden-sections
             (seq-keep (lambda (child)
                         (and (oref child hidden)
                              (cons (oref child type)
                                    (magit-bookmark--get-child-value child))))
                       (oref (magit-root-section) children)))
            bookmark)
          (user-error "Bookmarking is not implemented for ~a buffers"
                      (major-mode))))

    (define (magit--handle-bookmark bookmark)
      "Open a bookmark created by `magit--make-bookmark'.

Call the generic function `magit-bookmark-get-buffer-create' to get
the appropriate buffer without displaying it."
      (let ((buffer (magit-bookmark-get-buffer-create
                     bookmark
                     (bookmark-prop-get bookmark 'mode))))
        (set-buffer buffer) ; That is the interface we have to adhere to.
        (let ((hidden (bookmark-prop-get bookmark 'magit-hidden-sections)))
          (when hidden
            (with-current-buffer buffer
              (dolist (child (oref (magit-root-section) children))
                (if (member (cons (oref child type)
                                  (oref child value))
                            hidden)
                    (magit-section-hide child)
                    (magit-section-show child))))))
        ;; The `bookmark+` package's jump hook is not ported; with the
        ;; package absent its `bound-and-true-p` test is nil, as here.
        #f))

    (put 'magit--handle-bookmark 'bookmark-handler-type "Magit")

    ;;----------------------------------------------------------------
    ;; Bitmaps - `:2642'
    ;;----------------------------------------------------------------

    (define-fringe-bitmap 'magit-fringe-bitmap+
      (vector #b00000000 #b00011000 #b00011000 #b01111110
              #b01111110 #b00011000 #b00011000 #b00000000))

    (define-fringe-bitmap 'magit-fringe-bitmap-
      (vector #b00000000 #b00000000 #b00000000 #b01111110
              #b01111110 #b00000000 #b00000000 #b00000000))

    (define-fringe-bitmap 'magit-fringe-bitmap>
      (vector #b01100000 #b00110000 #b00011000 #b00001100
              #b00011000 #b00110000 #b01100000 #b00000000))

    (define-fringe-bitmap 'magit-fringe-bitmapv
      (vector #b00000000 #b10000010 #b11000110 #b01101100
              #b00111000 #b00010000 #b00000000 #b00000000))

    (define-fringe-bitmap 'magit-fringe-bitmap-bold>
      (vector #b11100000 #b01110000 #b00111000 #b00011100
              #b00011100 #b00111000 #b01110000 #b11100000))

    (define-fringe-bitmap 'magit-fringe-bitmap-boldv
      (vector #b10000001 #b11000011 #b11100111 #b01111110
              #b00111100 #b00011000 #b00000000 #b00000000))

    ;;----------------------------------------------------------------
    ;; The `thingatpt' seam, installed as the library loads
    ;;------------------------------------------------------------------
    ;;
    ;; `magit-thing-at-point' resolves `thing-at-point' through
    ;; `*thing-at-point-function*' because `thingatpt.el' was not
    ;; ported when the seam was declared. It is now, so the declaration
    ;; is given the real function - the install sits at the end of the
    ;; library, as an install of a library's own name must.
    (*thing-at-point-function* thing-at-point)
    )
)
