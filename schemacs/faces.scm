(define-library (schemacs faces)
  ;; This library mirrors GNU Emacs's `faces.el`: the faces themselves -
  ;; the named sets of attributes that text can be drawn with - and the
  ;; specs that say which attributes a face has on a given display.
  ;;
  ;; A face is three things stacked, and this library is the first two:
  ;;
  ;;   1. a *spec*, from `defface': a list of `(DISPLAY . ATTRIBUTES)'
  ;;      branches, of which the first whose DISPLAY matches the terminal
  ;;      is the one that counts;
  ;;   2. the *realized* attributes, which are what the spec's chosen
  ;;      branch came to;
  ;;   3. the `face' text property, which is how a face reaches
  ;;      characters at all - that is `(schemacs textprop)' and the
  ;;      display, not this.
  ;;
  ;; Three deviations, each stated where it is felt:
  ;;
  ;;  * **One frame.** Emacs realizes a face per frame, because the same
  ;;    face has to look different on a terminal and on a window system,
  ;;    and keeps `face-new-frame-defaults' for frames not made yet. There
  ;;    is one frame here, so there is one set of realized attributes, and
  ;;    the FRAME argument is accepted and not consulted. The meaning is
  ;;    unchanged - a spec is still chosen per display - but the storage is
  ;;    flatter.
  ;;  * **No Custom, no themes, no X resources.** `face-spec-recalc'
  ;;    applies the defface spec and the override spec and nothing else,
  ;;    which is those three steps with nothing in between.
  ;;  * **Attribute values are not resolved against a terminal here.**
  ;;    Emacs turns a colour name into a pixel, loads a font and drops
  ;;    what the display cannot show while *setting* the attribute. That
  ;;    is the fold-down `(schemacs xfaces)' does, one layer down,
  ;;    so this library records what a spec says and stops.
  ;;
  ;; See FACES-PLAN.txt for the plan this library is a step of.

  (import
    (only (schemacs custom) define-custom
          custom-handle-all-keywords *custom-declare-variable-hook*)
    (scheme base)
    (scheme char)
    ;; `(inexact->exact (truncate ...))' for a relative `:height' resolved
    ;; against an absolute one - Emacs's "relative X absolute => absolute".
    ;; `(inexact->exact (truncate ...))' for a relative `:height' resolved
    ;; against an absolute one - Emacs's "relative X absolute => absolute".
    ;; `caddr' is `(guile)''s - `color-dark-p''s blue component reads
    ;; it, as most of this tree's three-part accessors do.
    (only (guile) inexact->exact caddr)
    ;; `get' reads a face's `theme-face' property - the enabled themes'
    ;; specs, which `face-spec-recalc' now walks - and `plist-member' is
    ;; what finds `:extend' in the chosen branch. Both are `fns.c`'s,
    ;; which is `intervals.scm`'s until there is an `fns.sld` of its own.
    (only (schemacs intervals) get put plist-member)
    ;; `plist-get` is `fns.c`'s, for `face-attr-match-p`'s comparison
    ;; (`faces.el:1794`).
    (only (schemacs fns) plist-get)
    ;; `current-display' answers "is there a frame to realize a face
    ;; against?" - which is what Emacs's `(dolist (frame (frame-list))
    ;; (face-spec-recalc face frame))' asks, and why a `defface' at load
    ;; time recalculates nothing. It is #f until a front end opens the
    ;; display, which is Emacs's empty frame list.
    (only (schemacs dispnew) current-display
          ;; `xfaces.c` sets `windows_or_buffers_changed` when a face
          ;; changes (`:801`, `:3110`, `:3200`): the redisplay skips a
          ;; window whose glyph matrix is still good, so a face that moves
          ;; has to say so.
          set-windows-or-buffers-changed!))

  (export
   ;; the face table
   check-face
   face-list
   face-id
   facep
   make-face
   make-empty-face
   copy-face
   invert-face
   face-inverse-video-p
   internal-copy-lisp-face
   ;; reading
   face-all-attributes
   face-attribute
   face-attribute-specified-or
   face-foreground face-background face-extend-p
   face-attribute-merged-with
   face-attribute-relative-p
   face-documentation
   face-defface-spec
   face-override-spec
   internal-get-lisp-face-attribute
   merge-face-attribute
   ;; writing
   internal-set-lisp-face-attribute
   set-face-attribute
   set-face-background set-face-foreground
   set-face-underline set-face-inverse-video set-face-extend
   ;; specs
   custom-declare-face
   defface
   face-differs-from-default-p
   face-equal
   face-attr-construct
   face-attr-match-p
   face-attribute-name-alist
   face-default-spec
   face-spec-choose
   face-spec-match-p
   face-spec-recalc
   face-spec-reset-face
   face-spec-set
   face-spec-set-2
   face-user-default-spec
   face-spec-set-match-display
   ;; the valid values of an attribute, and the data they come from
   face-valid-attribute-values
   internal-lisp-face-attribute-values
   font-weight-table
   font-slant-table
   font-width-table
   x-bitmap-file-path
   *defined-colors-function*
   *font-family-list-function*
   *x-bitmap-file-path-files-function*
   ;; what the display can do, which the specs are chosen against
   display-supports-face-attributes-p
   display-color-p
   *display-color-cells*
   *display-type*
   *face-attribute-name-alist*
   *face-attributes*
   color-dark-p
   *frame-background-mode-function*
   ;; `realize_face`'s `SET_FRAME_GARBAGED` (`xfaces.c:6252`) - see below.
   *frame-garbage-function*
   *frame-background-mode*
   *undefined-face-attribute*
   *window-system*
   )

  (begin

    (define *face-attributes*
      ;; The attributes each face has been given, as an alist of
      ;; `(FACE . PLIST)'. Emacs holds these per frame
      ;; (`frame-face-alist') and keeps a separate set of defaults for
      ;; frames not made yet; one frame here means one set - see the
      ;; header.
      ;;
      ;; A parameter so that a test can bind it and get a clean slate,
      ;; which is this project's convention for state a test would
      ;; otherwise leak into the next one.
      ;;--------------------------------------------------------------
      (make-parameter '()))


    ;;----------------------------------------------------------------
    ;; The faces, and their attributes

    (define *face-attribute-name-alist*
      ;; GNU Emacs's `face-attribute-name-alist': every attribute a face
      ;; can have, with a descriptive name. The order is the order Emacs
      ;; lists them in, and `face-all-attributes' answers in it.
      ;;--------------------------------------------------------------
      '((:family . "font family")
        (:foundry . "font foundry")
        (:width . "character set width")
        (:height . "height in 1/10 pt")
        (:weight . "weight")
        (:slant . "slant")
        (:underline . "underline")
        (:overline . "overline")
        (:extend . "extend")
        (:strike-through . "strike-through")
        (:box . "box")
        (:inverse-video . "inverse-video display")
        (:foreground . "foreground color")
        (:background . "background color")
        (:stipple . "background stipple")
        (:inherit . "inheritance")))

    (define *undefined-face-attribute* 'unspecified)
    ;; ^ GNU Emacs's `unspecified': the value an attribute has when
    ;; nothing has set it, and not the same as nil (which says "off").


    ;;----------------------------------------------------------------
    ;; The valid values of a face attribute
    ;;
    ;; `face-valid-attribute-values' (`faces.el:1183') answers what an
    ;; attribute may be set to, which is what the Customize face editor
    ;; and `face-read-string' complete over. Three of its inputs live
    ;; above this library, and each arrives the way this tree spells an
    ;; upward call - a seam whose default answers "nothing", installed by
    ;; the library that owns the real thing:
    ;;
    ;;   * `defined-colors' is `faces.el''s but answers with the
    ;;     display's colours; implemented in `(schemacs xfaces)', which
    ;;     can see the terminal's colour list and the window system's;
    ;;   * `font-family-list' is `font.c''s (`font.c:4442') and
    ;;     `(schemacs font)' is above this library through
    ;;     `(schemacs frame)';
    ;;   * the bitmaps on `x-bitmap-file-path' are found with
    ;;     `directory-files' and the file predicates, likewise above.
    ;;
    ;; The font tables themselves are here rather than in `font.scm' for
    ;; the same import-graph reason: they are `font.c''s data
    ;; (`font.c:6003'), and both this file and `(schemacs xfaces)'
    ;; read them.

    (define font-weight-table
      ;; GNU Emacs's `font-weight-table' (`font.c:6003'): "Vector of
      ;; valid font weight values. Each element has the form:
      ;;     [NUMERIC-VALUE SYMBOLIC-NAME ALIAS-NAME ...]"
      ;;--------------------------------------------------------------
      (vector (vector 0 'thin)
              (vector 40 'ultra-light 'ultralight 'extra-light 'extralight)
              (vector 50 'light)
              (vector 55 'semi-light 'semilight 'demilight)
              (vector 80 'regular 'normal 'unspecified 'book)
              (vector 100 'medium)
              (vector 180 'semi-bold 'semibold 'demibold 'demi-bold 'demi)
              (vector 200 'bold)
              (vector 205 'extra-bold 'extrabold 'ultra-bold 'ultrabold)
              (vector 210 'black 'heavy)
              (vector 250 'ultra-heavy 'ultraheavy)))

    (define font-slant-table
      ;; GNU Emacs's `font-slant-table' (`font.c:6014').
      ;;--------------------------------------------------------------
      (vector (vector 0 'reverse-oblique 'ro)
              (vector 10 'reverse-italic 'ri)
              (vector 100 'normal 'r 'unspecified)
              (vector 200 'italic 'i 'ot)
              (vector 210 'oblique 'o)))

    (define font-width-table
      ;; GNU Emacs's `font-width-table' (`font.c:6021').
      ;;--------------------------------------------------------------
      (vector (vector 50 'ultra-condensed 'ultracondensed)
              (vector 63 'extra-condensed 'extracondensed)
              (vector 75 'condensed 'compressed 'narrow)
              (vector 87 'semi-condensed 'semicondensed 'demicondensed)
              (vector 100 'normal 'medium 'regular 'unspecified)
              (vector 113 'semi-expanded 'semiexpanded 'demiexpanded)
              (vector 125 'expanded)
              (vector 150 'extra-expanded 'extraexpanded)
              (vector 200 'ultra-expanded 'ultraexpanded 'wide)))

    (define (internal-lisp-face-attribute-values attribute)
      ;; GNU Emacs's `internal-lisp-face-attribute-values'
      ;; (`xfaces.c:4295'): the two boolean values for the attributes
      ;; that take one, and nil for the rest. Placed here, under its one
      ;; caller, because `xfaces.c` is above this library.
      ;;--------------------------------------------------------------
      (if (memq attribute '(:underline :overline :strike-through
                            :inverse-video :extend))
          (list #t #f)
          '()))

    (define (font-style-valid-values table)
      ;; The `mapcar' inside `face-valid-attribute-values'
      ;; (`faces.el:1196'): `(cons (symbol-name (aref x 1)) (aref x 1))'
      ;; for every element of TABLE - the canonical name, not the
      ;; aliases, so `ultra-light' is offered and `ultralight' is not.
      ;;--------------------------------------------------------------
      (map (lambda (x)
             (cons (symbol->string (vector-ref x 1)) (vector-ref x 1)))
           (vector->list table)))

    (define (face-valid-symbol-name x)
      ;; Emacs's `(symbol-name x)' as the boolean rows of
      ;; `internal-lisp-face-attribute-values' need it: `t' is `#t' here
      ;; and nil is `#f'. `(symbol-name nil)' is "nil" in Emacs and nil
      ;; is not a symbol here, so the answer is written out.
      ;;--------------------------------------------------------------
      (cond ((eq? x #t) "t")
            ((not x) "nil")
            (else (symbol->string x))))

    (define *defined-colors-function*
      ;; `(defined-colors FRAME)': installed by `(schemacs xfaces)'.
      ;;--------------------------------------------------------------
      (make-parameter (lambda (frame) '())))

    (define *font-family-list-function*
      ;; `(font-family-list FRAME)': installed by `(schemacs xfaces)'.
      ;;--------------------------------------------------------------
      (make-parameter (lambda () '())))

    (define *x-bitmap-file-path-files-function*
      ;; `(apply #'nconc (mapcar (lambda (dir) (and (file-readable-p
      ;; dir) (file-directory-p dir) (directory-files dir 'full)))
      ;; x-bitmap-file-path)': installed by `(schemacs xfaces)'.
      ;;--------------------------------------------------------------
      (make-parameter (lambda () '())))

    (define-custom x-bitmap-file-path
      ;; GNU Emacs's `x-bitmap-file-path' (`image.c:13765'), which
      ;; `cus-start.el' makes customizable. Placed here rather than
      ;; `image.scm' because `image.scm' imports this library and
      ;; `face-valid-attribute-values' reads the option.
      ;;--------------------------------------------------------------
      '("/usr/include/X11/bitmaps")
      "List of directories to search for bitmap files for X.
The `xbm' image type is recognized by its content, not its extension."
      :type '(repeat directory) :group 'installation)

    (define (face-valid-attribute-values attribute . args)
      ;; GNU Emacs's `face-valid-attribute-values' (`faces.el:1183'):
      ;; "Return valid values for face attribute ATTRIBUTE. The optional
      ;; argument FRAME is used to determine available fonts and colors.
      ;; If it is nil or not specified, the selected frame is used.
      ;; Value is an alist of (NAME . VALUE) if ATTRIBUTE expects a value
      ;; out of a set of discrete values. Value is `integerp' if
      ;; ATTRIBUTE expects an integer value."
      ;;
      ;; **FRAME is not consulted**, as everywhere in this library: the
      ;; frame system is the `*window-system*' binding (`(window-system
      ;; frame)' in Emacs, which the front ends set as they open). The
      ;; one place it would matter is a frame on a display of a different
      ;; kind, and there is one display here.
      ;;--------------------------------------------------------------
      (let* ((frame (if (and (pair? args) (car args)) (car args) #f))
             (valid
              (cond
               ((eq? attribute ':family)
                (if (*window-system*)
                    (map (lambda (x) (cons x x))
                         ((*font-family-list-function*)))
                    ;; "Only one font on TTYs."
                    (list (cons "default" "default"))))
               ((eq? attribute ':foundry)
                ;; "-1" in Emacs's `internal-lisp-face-attribute-values'
                ;; sense: the list holding nil.
                (list #f))
               ((eq? attribute ':width)
                (font-style-valid-values font-width-table))
               ((eq? attribute ':weight)
                (font-style-valid-values font-weight-table))
               ((eq? attribute ':slant)
                (font-style-valid-values font-slant-table))
               ((or (eq? attribute ':inverse-video) (eq? attribute ':extend))
                (map (lambda (x) (cons (face-valid-symbol-name x) x))
                     (internal-lisp-face-attribute-values attribute)))
               ((or (eq? attribute ':underline) (eq? attribute ':overline)
                    (eq? attribute ':strike-through)
                    (eq? attribute ':box))
                (if (*window-system*)
                    ;; A window system can colour an underline, an
                    ;; overline, a strike-through or a box, so every
                    ;; colour is a valid value for them.
                    (append (map (lambda (x) (cons (face-valid-symbol-name x) x))
                                 (internal-lisp-face-attribute-values
                                  attribute))
                            (map (lambda (c) (cons c c))
                                 ((*defined-colors-function*) frame)))
                    (map (lambda (x) (cons (face-valid-symbol-name x) x))
                         (internal-lisp-face-attribute-values attribute))))
               ((or (eq? attribute ':foreground)
                    (eq? attribute ':background))
                (map (lambda (c) (cons c c))
                     ((*defined-colors-function*) frame)))
               ((eq? attribute ':height) 'integerp)
               ((eq? attribute ':stipple)
                ;; "No stipple on w32" - and none on a terminal.
                (and (memq (*window-system*) '(x ns pgtk haiku))
                     (map (lambda (item) (cons item item))
                          ((*x-bitmap-file-path-files-function*)))))
               ((eq? attribute ':inherit)
                (cons (cons "none" #f)
                      (map (lambda (c) (cons (symbol->string c) c))
                           (face-list))))
               (else (error "Internal error")))))
        ;; `(if (and (listp valid) (not (memq attribute '(:inherit))))
        ;;      (nconc (list (cons "unspecified" 'unspecified)) valid)
        ;;    valid)'. `listp' is true of Emacs's nil, which is both `#f'
        ;; and `'()' here, so an attribute whose answer is nil (`:stipple'
        ;; on a terminal) still gets the "unspecified" row - and
        ;; `integerp' passes through untouched.
        (if (and (not (eq? valid 'integerp))
                 (not (memq attribute '(:inherit))))
            (cons (cons "unspecified" 'unspecified)
                  (if valid valid '()))
            valid)))

    (define (facep face)
      ;; GNU Emacs's `facep': whether FACE names a face. "A face name can
      ;; be a string or a symbol" - Emacs's `internal-lisp-face-p` takes
      ;; both, so `(facep "bold")` is true there; a string is compared by
      ;; the symbol it names, case-sensitively (`(facep "BOLD")` is nil in
      ;; Emacs too).
      ;;--------------------------------------------------------------
      (let ((name (cond ((symbol? face) face)
                        ((string? face) (string->symbol face))
                        (else #f))))
        (and name (assq name (*face-attributes*)) #t)))

    (define (check-face face)
      ;; GNU Emacs's `check-face': FACE, or an error naming it.
      ;;--------------------------------------------------------------
      (or (and (facep face) face)
          (error "Invalid face" face)))

    (define (face-list)
      ;; GNU Emacs's `face-list': every face that exists.
      ;;--------------------------------------------------------------
      (map car (*face-attributes*)))

    (define %face-id-next 1)
    ;; ^ The next internal face id to hand out. Emacs numbers faces in
    ;; the C's face table; here the number is recorded on the face's
    ;; symbol property `face-id' the first time `face-id' asks, so it is
    ;; stable for the life of the process. `default' is 0, as in Emacs.
    (define (face-id face . rest)
      ;; GNU Emacs's `face-id' (`faces.el:286'): "Return the internal ID
      ;; of face with name FACE. If FACE is a face-alias, return the ID
      ;; of the target face."
      ;;
      ;; The optional FRAME is ignored, as in Emacs: a face's id is the
      ;; same for every frame.
      ;;--------------------------------------------------------------
      (let* ((name (if (string? face) (string->symbol face) face))
             (target (or (get name 'face-alias) name)))
        (check-face target)
        (or (get target 'face-id)
            (let ((id (if (eq? target 'default)
                          0
                          (let ((n %face-id-next))
                            (set! %face-id-next (+ n 1))
                            n))))
              (put target 'face-id id)
              id))))

    (define (make-face face)
      ;; GNU Emacs's `make-face': a face with no attributes set, made if
      ;; it does not exist and answered with if it does.
      ;;--------------------------------------------------------------
      (unless (facep face)
        (*face-attributes*
         (cons (cons face '()) (*face-attributes*))))
      face)

    (define (make-empty-face face)
      ;; GNU Emacs's `make-empty-face' (`faces.el:212'): "Define a new,
      ;; empty face named FACE.  If FACE already exists, make it empty."
      ;;
      ;; The C behind it is `internal-make-lisp-face (face, t)', where the
      ;; `t' forces every attribute to `unspecified' even for a face that
      ;; already existed.
      ;;--------------------------------------------------------------
      (if (facep face)
          (let loop ((rest (*face-attributes*)) (acc '()))
            (cond ((null? rest) (*face-attributes* (reverse acc)))
                  ((eq? (caar rest) face)
                   (loop (cdr rest) (cons (cons face '()) acc)))
                  (else (loop (cdr rest) (cons (car rest) acc)))))
          (make-face face))
      face)

    (define (internal-copy-lisp-face from to . args)
      ;; The C `internal-copy-lisp-face': copy every attribute FROM has
      ;; onto TO.  FRAME and NEW-FRAME are accepted and not consulted:
      ;; this tree keeps one attribute set rather than one per frame (see
      ;; the header), so the C's per-frame copy is the same copy for every
      ;; frame.
      ;;--------------------------------------------------------------
      (let ((attrs (cdr (assq (check-face from) (*face-attributes*)))))
        (check-face to)
        (let loop ((rest (*face-attributes*)) (acc '()))
          (cond ((null? rest) (*face-attributes* (reverse acc)))
                ((eq? (caar rest) to)
                 (loop (cdr rest) (cons (cons to (append attrs '())) acc)))
                (else (loop (cdr rest) (cons (car rest) acc)))))
        to))

    (define (copy-face old-face new-face . args)
      ;; GNU Emacs's `copy-face' (`faces.el:232'): "Define a face named
      ;; NEW-FACE, which is a copy of OLD-FACE."
      ;;
      ;; The FRAME/NEW-FRAME arms are Emacs's; with no FRAME it copies for
      ;; every existing frame and then the frame-independent defaults, and
      ;; with one attribute set here those are one copy (named departure).
      ;;--------------------------------------------------------------
      (let ((frame (if (pair? args) (car args) #f))
            (new-frame (if (and (pair? args) (pair? (cdr args))) (cadr args) #f)))
        (if (not frame)
            (begin
              (when new-frame
                (error "Copying face ~a from all frames to one frame"
                       old-face))
              (make-empty-face new-face)
              ;; Every frame has the same attribute set here, so the loop
              ;; over `(frame-list)' and the `t' pass copy the same set.
              (internal-copy-lisp-face old-face new-face))
            (begin
              (make-empty-face new-face)
              (internal-copy-lisp-face old-face new-face new-frame)))
        new-face))

    (define (internal-get-lisp-face-attribute face attribute . args)
      ;; The C `internal-get-lisp-face-attribute': ATTRIBUTE's value on
      ;; FACE, or `unspecified' when nothing has set it.
      ;;
      ;; Emacs reads this off the *frame* the face is realized on; there
      ;; is one frame here, so there is one set of realized attributes
      ;; and the frame argument is accepted and not consulted. That is a
      ;; deviation of the data model, not of the meaning: see the header.
      ;;--------------------------------------------------------------
      (let ((entry (assq (check-face face) (*face-attributes*))))
        ;; **No fallback is invented here.** The `default' face answers a
        ;; `:height' because the two places Emacs writes one into the
        ;; LFace are ported - `face-spec-reset-face' pins it to 1 on a
        ;; non-graphic frame (`faces.el:1667') and leaves a realized
        ;; height alone on a graphic one, and the GUI front end fills it
        ;; from the frame's font the way `set_lface_from_font'
        ;; (`xfaces.c:2211') does (`pgtk-ensure-font!'). Answering a
        ;; made-up height here looked like a fix and was a departure: it
        ;; said 100 on a terminal, where Emacs says 1.
        (and entry
             (let loop ((plist (cdr entry)))
               (cond ((not (and (pair? plist) (pair? (cdr plist))))
                      *undefined-face-attribute*)
                     ((eq? (car plist) attribute) (cadr plist))
                     (else (loop (cddr plist))))))))

    (define (face-attribute-relative-p attribute value)
      ;; GNU Emacs's `face-attribute-relative-p' (`xfaces.c:4193'). Its
      ;; docstring is the whole rule:
      ;;
      ;;   "A relative value is one that doesn't entirely override
      ;;    whatever is inherited from another face. For most possible
      ;;    attributes, the only relative value that users see is
      ;;    `unspecified'. However, for `:height', floating point values
      ;;    are also relative."
      ;;
      ;; So `unspecified' is relative for *every* attribute, `:height' is
      ;; relative for anything that is not a fixnum, and nothing else is
      ;; relative at all. **This used to answer `t' for `:weight bold',
      ;; `:slant italic', a coloured `:underline' and a `:box' list,
      ;; which is not this function.** Those values are merged rather
      ;; than replaced, but by `merge_face_vectors' (`xfaces.sld'), and
      ;; conflating the two made `face-remap-order' sort absolute
      ;; remappings as if they were relative.
      ;;--------------------------------------------------------------
      (cond
       ((eq? value *undefined-face-attribute*) #t)
       ((eq? attribute ':height) (not (and (integer? value) (exact? value))))
       (else #f)))

    (define (merge-face-attribute attribute value1 value2)
      ;; The C `merge_face_attribute', which is *much* smaller than it
      ;; looks like it should be: a relative VALUE1 is only actually
      ;; resolved for `:height'. For every other attribute the relative
      ;; value is handed back as it stands, so `face-attribute' with
      ;; INHERIT may still answer a relative value - which its docstring
      ;; says it may, and is why the display does not use this function.
      ;;
      ;; The display merges faces with `merge_face_vectors' instead, which
      ;; resolves weight, slant, underline and the rest as it walks
      ;; `:inherit'. That is a different function in a different file
      ;; (`xfaces.c') and belongs to `(schemacs xfaces)'.
      ;;--------------------------------------------------------------
      (cond
       ((eq? value1 *undefined-face-attribute*) value2)
       ((eq? attribute ':height)
        ;; `merge_face_heights' (`xfaces.c:2253'), which this C function
        ;; calls: a fixnum is absolute and is used as it stands; a
        ;; flonum is a *scale* of VALUE2, and "relative X absolute =>
        ;; absolute".
        (cond
         ((and (integer? value1) (exact? value1)) value1)
         ((and (real? value1) (number? value2))
          (if (and (integer? value2) (exact? value2))
              (inexact->exact (truncate (* value1 value2)))
              (* value1 value2)))
         (else value1)))
       (else value1)))

    (define (face-attribute-merged-with attribute value faces . args)
      ;; GNU Emacs's `face-attribute-merged-with': VALUE merged with the
      ;; faces it inherits from, until it is no longer relative.
      ;;--------------------------------------------------------------
      (cond
       ((not (face-attribute-relative-p attribute value)) value)
       ((null? faces) value)
       ((pair? faces)
        (face-attribute-merged-with
         attribute
         (face-attribute-merged-with attribute value (car faces))
         (cdr faces)))
       (else
        ;; "It's not resource, but it's a list of faces. One of them may
        ;; not exist." - `faces.el`'s own guard in
        ;; `face-attribute-merged-with`: an inherited face that is not
        ;; defined contributes nothing. A theme converted from Modus
        ;; inherits faces this editor has no `defface` for
        ;; (`modus-themes-ui-variable-pitch` is one), and raising
        ;; "Invalid face" there killed the whole redisplay.
        (merge-face-attribute attribute value
                              (if (facep faces)
                                  (face-attribute faces attribute #f #t)
                                  *undefined-face-attribute*)))))

    (define (face-attribute face attribute . args)
      ;; GNU Emacs's `face-attribute': ATTRIBUTE's value on FACE.
      ;;
      ;; The optional arguments are FRAME and then INHERIT
      ;; (`(face-attribute FACE ATTRIBUTE &optional FRAME INHERIT)').
      ;; FRAME is accepted and not consulted: Emacs reads the attribute
      ;; off the frame the face is realized on, and there is one frame
      ;; here - the same deviation `internal-get-lisp-face-attribute'
      ;; documents.
      ;;
      ;; **It read INHERIT where FRAME belongs until 2026-11-09.** Every
      ;; existing caller that passed an INHERIT passed a FRAME first
      ;; (`(face-attribute FACE A #f INHERIT)'), so the two shapes
      ;; agreed; the omarchy port's `(face-attribute 'default :height
      ;; FRAME)' is the first that passes only a FRAME, and it was read
      ;; as an inherit face.
      ;;
      ;; With no INHERIT only what FACE itself defines is read, so the
      ;; answer may be `unspecified` or a relative value; with INHERIT the
      ;; value is merged with the faces `:inherit' names, and with
      ;; INHERIT = `default' (or a face) it is merged with that too, until
      ;; it is absolute. That is what makes `(face-attribute F :weight nil
      ;; 'default)' always answer a weight.
      ;;--------------------------------------------------------------
      (let ((frame (if (pair? args) (car args) #f))
            (inherit (if (and (pair? args) (pair? (cdr args))) (cadr args) #f)))
        (let* ((value (internal-get-lisp-face-attribute face attribute frame))
               (value (if (and inherit (face-attribute-relative-p attribute value))
                          (let ((inh-from (face-attribute face ':inherit)))
                            (if (or (not inh-from)
                                    (eq? inh-from *undefined-face-attribute*))
                                value
                                (face-attribute-merged-with
                                 attribute value inh-from)))
                          value)))
          (if (and inherit
                   (not (eq? inherit #t))
                   (face-attribute-relative-p attribute value))
              (face-attribute-merged-with attribute value inherit)
              value))))

    (define-syntax face-attribute-specified-or
      ;; GNU Emacs's `face-attribute-specified-or' (`faces.el:518'):
      ;; "Return VALUE or, if it's `unspecified', the result of
      ;; evaluating BODY."
      (syntax-rules ()
        ((_ value body ...)
         (let ((specified value))
           (if (eq? specified 'unspecified)
               (begin body ...)
               specified)))))

    (define (face-foreground face . args)
      ;; GNU Emacs's `face-foreground' (`faces.el:526'): "Return the
      ;; foreground color name of FACE, or nil if unspecified."
      ;; FRAME and INHERIT are `face-attribute''s.
      ;;--------------------------------------------------------------
      (face-attribute-specified-or
       (apply face-attribute face ':foreground args)
       #f))

    (define (face-background face . args)
      ;; GNU Emacs's `face-background' (`faces.el`): "Return the
      ;; background color name of FACE, or nil if unspecified."
      ;; FRAME and INHERIT are `face-attribute''s.
      ;;--------------------------------------------------------------
      (face-attribute-specified-or
       (apply face-attribute face ':background args)
       #f))

    (define (face-inverse-video-p face . args)
      ;; GNU Emacs's `face-inverse-video-p' (`faces.el:605'): non-nil when
      ;; FACE specifies a non-nil `:inverse-video'.
      ;;--------------------------------------------------------------
      (eq? (apply face-attribute face ':inverse-video args) #t))

    (define (face-extend-p face . args)
      ;; GNU Emacs's `face-extend-p' (`faces.el:635`): "Return non-nil if
      ;; FACE specifies a non-nil extend."
      ;;--------------------------------------------------------------
      (eq? (apply face-attribute face ':extend args) #t))

    (define (invert-face face . args)
      ;; GNU Emacs's `invert-face' (`faces.el:1072'): "Swap the foreground
      ;; and background colors of FACE."
      ;;
      ;; "If FACE specifies neither foreground nor background color, set
      ;; its foreground and background to the background and foreground of
      ;; the default face."
      ;;--------------------------------------------------------------
      (let ((frame (if (pair? args) (car args) #f)))
        (let ((fg (face-attribute face ':foreground frame))
              (bg (face-attribute face ':background frame)))
          (if (not (and (eq? fg 'unspecified) (eq? bg 'unspecified)))
              (set-face-attribute face frame
                                  ':foreground bg ':background fg)
              (set-face-attribute face frame
                                  ':foreground (face-attribute 'default ':background frame)
                                  ':background (face-attribute 'default ':foreground frame))))
        face))

    (define (face-equal face1 face2 . args)
      ;; GNU Emacs's `face-equal' (`faces.el:295'): "Non-nil if faces
      ;; FACE1 and FACE2 are equal.  Faces are considered equal if all
      ;; their attributes are equal."
      ;;
      ;; The C's `internal-lisp-face-equal-p' compares the two faces'
      ;; *realized* attribute vectors (inheritance merged in) over every
      ;; attribute but `:font'. This walks `face-attribute-name-alist'
      ;; with INHERIT t, which is the same merged value
      ;; `face-differs-from-default-p' reads; `:font' is included and
      ;; answers alike for faces that name no font. FRAME is accepted
      ;; and not consulted, as in `face-attribute' above.
      ;;--------------------------------------------------------------
      (let ((frame (if (pair? args) (car args) #f))
            (equal #t))
        (for-each
         (lambda (pair)
           (if (not (equal? (face-attribute face1 (car pair) frame #t)
                            (face-attribute face2 (car pair) frame #t)))
               (set! equal #f)))
         *face-attribute-name-alist*)
        equal))

    (define (face-differs-from-default-p face . args)
      ;; GNU Emacs's `face-differs-from-default-p' (`faces.el:304'):
      ;; "Return non-nil if FACE displays differently from the default
      ;; face."
      ;;
      ;; The C's walk is Emacs's: every attribute but `:inherit` and
      ;; `:extend` (a difference in either teaches nothing about how the
      ;; face looks), read with INHERIT t, and the first one that is
      ;; neither `unspecified` nor unsupported by the display is the
      ;; answer. `occur-1` asks it of `list-matching-lines-prefix-face`.
      ;;--------------------------------------------------------------
      (let* ((frame (if (pair? args) (car args) #f))
             (attrs (let loop ((rest *face-attribute-name-alist*)
                               (acc '()))
                      (cond ((null? rest) (reverse acc))
                            ((or (eq? (car (car rest)) ':inherit)
                                 (eq? (car (car rest)) ':extend))
                             (loop (cdr rest) acc))
                            (else (loop (cdr rest)
                                        (cons (car (car rest)) acc))))))
             (differs #f))
        (let loop ((rest attrs))
          (cond (differs differs)
                ((null? rest) #f)
                (else
                 (let* ((attr (car rest))
                        (attr-val (face-attribute face attr frame #t)))
                   (when (and (not (eq? attr-val 'unspecified))
                              ;; Emacs passes FRAME here too; this
                              ;; tree's function takes the attributes
                              ;; alone (there is one frame).
                              (display-supports-face-attributes-p
                               (list attr attr-val)))
                     (set! differs attr))
                   (loop (cdr rest))))))))

    (define (face-all-attributes face . args)
      ;; GNU Emacs's `face-all-attributes': every attribute of FACE as an
      ;; alist, in `face-attribute-name-alist' order.
      ;;--------------------------------------------------------------
      (map (lambda (pair)
             (cons (car pair) (face-attribute face (car pair) #t 'default)))
           *face-attribute-name-alist*))

    ;;----------------------------------------------------------------
    ;; What the display can do
    ;;
    ;; `face-spec-choose' picks a `defface' branch by asking these. On a
    ;; terminal they are nearly constant, so they are parameters: a test
    ;; can bind them and a future window-system backend can set them.

    (define *window-system*
      ;; GNU Emacs's `(window-system FRAME)': #f on a terminal, and a
      ;; symbol naming the window system otherwise. A `(type tty)' branch
      ;; of a spec matches exactly when this is #f.
      ;;--------------------------------------------------------------
      (make-parameter #f))

    (define *display-type*
      ;; GNU Emacs's `display-type' frame parameter: `color', `grayscale'
      ;; or `mono'.
      ;;--------------------------------------------------------------
      (make-parameter 'color))

    (define *display-color-cells*
      ;; GNU Emacs's `(display-color-cells FRAME)': how many colours the
      ;; display has. This is what a `(min-colors 8)' branch is tested
      ;; against, and it is why a spec written for 88 colours falls
      ;; through to its `(t ...)' branch on an 8-colour terminal.
      ;;--------------------------------------------------------------
      (make-parameter 8))

    (define (display-color-p . args)
      ;; GNU Emacs's `display-color-p` (`faces.el:1967`): "Return t if
      ;; DISPLAY supports color." On a window-system frame that is
      ;; `xw_display_color_p` - true for every Gtk visual - and on a
      ;; terminal `tty_display_color_p`, which is "more than two colour
      ;; cells" (`frame.scm`'s `display-type` tests the same number).
      ;;
      ;; **The DISPLAY argument is not carried**: the colour state here
      ;; is a binding around the display being worked on
      ;; (`*display-color-cells*`), and every caller - the tool bar's
      ;; image chooser is the first - asks about that one.
      ;;--------------------------------------------------------------
      (> (*display-color-cells*) 2))

    (define-custom *frame-background-mode*
      ;; GNU Emacs's `frame-background-mode': `light' or `dark', or #f
      ;; when it is not known - in which case a `(background dark)'
      ;; branch does not match either way, which is what Emacs does until
      ;; something asks the terminal.
      ;;
      ;; **It is also the user's override**, which is the sense Emacs's
      ;; defvar has (`frame.el:1467'): "If non-nil, use that setting
      ;; rather than determine the background mode from the frame
      ;; color". `frame-terminal-default-bg-mode' asks it first, and
      ;; `frame--current-background-mode''s computed answer is what it
      ;; falls through to.
      ;;--------------------------------------------------------------
       #f
      "The brightness of the background.
Set this to the symbol `dark' if your background color is dark,
`light' if your background is light, or nil (automatic by default)
if you want Emacs to examine the brightness for you.

If you change this without using customize, you should use
`frame-set-background-mode' to update existing frames;
e.g. (mapc \\='frame-set-background-mode (frame-list))."
      :type '(choice (const dark) (const light) (const :tag "automatic" nil)) :group 'faces)

    ;; **The Emacs name of this parameter, for theme data.** A theme file
    ;; is written in Emacs's names, and this tree's dynamically bound
    ;; variables carry stars; `frame-background-mode` is the one variable
    ;; a Modus-derived theme sets, so its two halves are registered under
    ;; the Emacs name - where `custom--getter` and `custom--setter` read
    ;; them - while the starred parameter stays the name a library here
    ;; uses.
    (put 'frame-background-mode 'custom-reader
         (lambda () (*frame-background-mode*)))
    (put 'frame-background-mode 'custom-writer
         (lambda (symbol value) (*frame-background-mode* value)))

    ;; The relative luminance a background must fall under to count as
    ;; dark - `faces.el:1894''s "cut-off value determined
    ;; experimentally".
    (define *color-luminance-dark-limit* 0.325)

    (define (color-dark-p rgb)
      ;; GNU Emacs's `color-dark-p' (`faces.el:1900'): "Whether RGB is
      ;; more readable against white than black. RGB is a 3-element list
      ;; (R G B), each component in the range [0,1]."
      ;;
      ;; "Compute the relative luminance after gamma-correcting
      ;; (assuming sRGB), and compare to a cut-off value determined
      ;; experimentally." The gamma is 2.2, "an approximation to sRGB
      ;; gamma; it should be good enough for the purpose of this
      ;; function", and the components weigh as the CIE curve does.
      ;;--------------------------------------------------------------
      (let* ((r (expt (car rgb) 2.2))
             (g (expt (cadr rgb) 2.2))
             (b (expt (caddr rgb) 2.2))
             (y (+ (* r 0.2126) (* g 0.7152) (* b 0.0722))))
        (< y *color-luminance-dark-limit*)))

    (define (display-supports-face-attributes-p options)
      ;; GNU Emacs's `display-supports-face-attributes-p': whether the
      ;; display can show the attributes in OPTIONS, a plist. A terminal
      ;; can show weight, slant, underline and inverse-video and not much
      ;; else; a window-system frame can also show a box, which is the
      ;; `(supports :box t)' several of the standard specs test.
      ;;--------------------------------------------------------------
      ;; OPTIONS is a list of attribute plists (Emacs's
      ;; `display-supports-face-attributes-p' docstring); the specs in
      ;; this tree often pass the one plist directly, so a first element
      ;; that is not a list means the flat spelling.  Every set must be
      ;; supported.
      (let ((sets (if (and (pair? options) (pair? (car options)))
                      options
                      (list options))))
        (let loop-sets ((sets sets))
          (if (null? sets)
              #t
              (and (let loop ((rest (car sets)))
                     (cond
                      ((not (and (pair? rest) (pair? (cdr rest)))) #t)
         ((memq (car rest) '(:weight :slant :underline :inverse-video
                                      :foreground :background))
          (loop (cddr rest)))
         ;; **A window-system frame draws a box and a terminal does
         ;; not.** `(supports :box t)' is the conjunct `mode-line-highlight'
         ;; and a good many theme specs are built on, and the C's
         ;; `Fdisplay_supports_face_attributes_p' answers it by asking the
         ;; frame's output what it can draw: a toolkit frame can, a
         ;; terminal's character cells cannot. Answering no always sent a
         ;; GUI frame to the spec's `:inherit highlight' branch.
                      ((eq? (car rest) ':box)
                       (if (*window-system*) (loop (cddr rest)) #f))
                      (else #f)))
                   (loop-sets (cdr sets)))))))

    (define (face-spec-set-match-display display)
      ;; GNU Emacs's `face-spec-set-match-display': whether DISPLAY, one
      ;; conjunct list from a spec, matches this display. Every conjunct
      ;; must match; a conjunct is `(REQ OPTION ...)'.
      ;;--------------------------------------------------------------
      ;; **Two spellings of Elisp's `t' meet here.** This tree's own
      ;; `defface' specs write `#t' for "matches every display", but a
      ;; *theme file* carries Elisp data: inside a backquoted spec the
      ;; symbol `t' is literal, and Emacs compares against that symbol
      ;; (`faces.el', `face-spec-set-match-display' starts `(if (eq
      ;; conjuncts t) ...)'). A stock theme's `((t (:inherit ...)))'
      ;; therefore read as a conjunct list beginning with the symbol `t'
      ;; and failed as "expecting pair" - every theme converted from
      ;; GNU Emacs's `etc/themes' has entries of that shape.
      ;;--------------------------------------------------------------
      (if (or (eq? display #t) (eq? display 't))
          #t
          (let loop ((conjuncts display) (match #t))
            (cond
             ;; A nil DISPLAY matches every display and specifies
             ;; nothing: Emacs's `(while (and conjuncts match) ...)'
             ;; never runs for it. Nil is `#f` as well as `'()` here, so
             ;; the test is `pair?` - an entry of `(TAB-LINE-TAB (#f))`
             ;; in a generated theme is exactly this case.
             ((or (not match) (not (pair? conjuncts))) match)
             (else
              (let* ((conjunct (car conjuncts))
                     (req (car conjunct))
                     (options (cdr conjunct)))
                (loop (cdr conjuncts)
                      (cond
                       ((eq? req 'type)
                        (or (and (memq (*window-system*) options) #t)
                            (and (not (*window-system*))
                                 (memq 'tty options)
                                 #t)))
                       ((eq? req 'min-colors)
                        (and (>= (*display-color-cells*) (car options)) #t))
                       ((eq? req 'class)
                        (and (memq (*display-type*) options) #t))
                       ((eq? req 'background)
                        (and (memq (*frame-background-mode*) options) #t))
                       ((eq? req 'supports)
                        (display-supports-face-attributes-p options))
                       (else
                        (error "Unknown req" req options))))))))))

    (define (face-spec-choose spec . args)
      ;; GNU Emacs's `face-spec-choose': the attributes SPEC picks for
      ;; this display - the first branch whose condition matches.
      ;;
      ;; **The arguments are Emacs's** (`faces.el:1602'):
      ;; `(face-spec-choose SPEC &optional FRAME NO-MATCH-RETVAL)'. FRAME
      ;; is accepted and not consulted (one frame, as `face-attribute`
      ;; says), and the *second* optional is the value answered when
      ;; nothing matches. It used to take NO-MATCH as its first optional;
      ;; every caller passed it that way, which is why nothing noticed.
      ;;
      ;; A `default' condition is not a condition: it sets the attributes
      ;; that following branches are *appended to*, which is how
      ;; `mode-line-inactive' inherits from `mode-line' and then adds its
      ;; own. If nothing matches and there was a default, the default is
      ;; the whole answer.
      ;;--------------------------------------------------------------
      (let ((no-match (if (and (pair? args) (pair? (cdr args)))
                          (cadr args)
                          #f)))
        (let loop ((tail spec) (result #f) (defaults #f) (found #f))
          (cond
           ;; A face with no spec of this kind has #f, not the empty list -
           ;; `face-spec-recalc' asks for both specs either way.
           ((not (pair? tail))
            (cond (defaults (append defaults (or result '())))
                  (found result)
                  (else no-match)))
           (else
            (let* ((entry (car tail))
                   ;; "`(car nil)` is nil" - an entry that is not a pair is
                   ;; Elisp's nil entry, which matches and sets nothing.
                   (display (if (pair? entry) (car entry) #f))
                   (attrs (if (pair? entry) (cdr entry) '()))
                   ;; An old-style entry is `(DISPLAY ATTRS)' with the
                   ;; attributes as one list; a new-style one is
                   ;; `(DISPLAY ATTR VALUE ...)'.
                   ;; **An entry may name no attributes at all**, which
                   ;; is `defface menu`'s `(type x-toolkit)` branch: it
                   ;; matches a GUI frame and specifies nothing. `(cdr
                   ;; attrs)` on the empty list raised here, so the one
                   ;; spec in Emacs with an empty branch could not be
                   ;; ported.
                   (thisval (cond ((null? attrs) '())
                                  ((null? (cdr attrs)) (car attrs))
                                  (else attrs))))
              (cond
               ((eq? display 'default)
                (loop (cdr tail) result thisval found))
               ((face-spec-set-match-display display)
                (loop '() thisval defaults #t))
               (else (loop (cdr tail) result defaults found)))))))))

    (define face-attribute-name-alist
      ;; GNU Emacs's `face-attribute-name-alist' (`faces.el:1246').
      '((:family . "font family")
        (:foundry . "font foundry")
        (:width . "character set width")
        (:height . "height in 1/10 pt")
        (:weight . "weight")
        (:slant . "slant")
        (:underline . "underline")
        (:overline . "overline")
        (:extend . "extend")
        (:strike-through . "strike-through")
        (:box . "box")
        (:inverse-video . "inverse-video display")
        (:foreground . "foreground color")
        (:background . "background color")
        (:stipple . "background stipple")
        (:inherit . "inheritance")))

    (define (face-attr-construct face . rest)
      ;; GNU Emacs's `face-attr-construct' (`faces.el:1536'): "Return a
      ;; `defface'-style attribute list for FACE. ... a property list of
      ;; pairs ATTRIBUTE VALUE for all specified face attributes".
      ;;
      ;; FRAME is accepted and not consulted, as `face-attribute` there.
      ;; The pairs are pushed like Emacs's `nconc (list attr value)
      ;; result`, so the answer is in reverse alist order.
      ;;--------------------------------------------------------------
      (let ((frame (and (pair? rest) (car rest))))
        (let loop ((entries face-attribute-name-alist) (result '()))
          (if (null? entries)
              result
              (let* ((attribute (car (car entries)))
                     (value (face-attribute face attribute frame)))
                (loop (cdr entries)
                      (if (eq? value 'unspecified)
                          result
                          (append (list attribute value) result))))))))

    (define (face-attr-match-p face attrs . rest)
      ;; GNU Emacs's `face-attr-match-p' (`faces.el:1794'): "Return t if
      ;; attributes of FACE match values in plist ATTRS."
      ;;--------------------------------------------------------------
      (let ((frame (and (pair? rest) (car rest))))
        (let* ((bold (and (plist-member attrs ':bold)
                          (not (plist-member attrs ':weight))))
               (italic (and (plist-member attrs ':italic)
                            (not (plist-member attrs ':slant))))
               (plist (if (or bold italic)
                          (append attrs '())
                          attrs)))
          ;; Handle the Emacs 20 :bold and :italic properties.
          (when bold
            (set! plist (plist-put plist ':weight 'bold)))
          (when italic
            (set! plist (plist-put plist ':slant 'italic)))
          (let loop ((entries face-attribute-name-alist) (match #t))
            (if (or (not match) (null? entries))
                match
                (let* ((attr (car (car entries)))
                       (specified (if (plist-member plist attr)
                                      (plist-get plist attr)
                                      'unspecified))
                       (value-now (face-attribute face attr frame)))
                  (loop (cdr entries)
                        (equal? specified value-now))))))))

    (define (face-spec-match-p face spec . rest)
      ;; GNU Emacs's `face-spec-match-p' (`faces.el:1825'): "Return t if
      ;; FACE, on FRAME, matches what SPEC says it should look like."
      ;;--------------------------------------------------------------
      (let ((frame (and (pair? rest) (car rest))))
        (face-attr-match-p face (face-spec-choose spec frame) frame)))

    (define (face-default-spec face)
      ;; GNU Emacs's `face-default-spec' (`faces.el:1830'): "Return the
      ;; default face-spec for FACE, ignoring any user customization."
      ;;--------------------------------------------------------------
      (face-defface-spec face))

    (define (face-user-default-spec face)
      ;; GNU Emacs's `face-user-default-spec' (`faces.el:1837'): "Return
      ;; the user's customized face-spec for FACE, or the default if
      ;; none."
      ;;--------------------------------------------------------------
      (or (get face 'customized-face)
          (get face 'saved-face)
          (face-default-spec face)))

    (define (internal-set-lisp-face-attribute face attribute value)
      ;; The C `internal-set-lisp-face-attribute`: ATTRIBUTE of FACE
      ;; becomes VALUE.
      ;;
      ;; Emacs sets it on a frame and does the work of turning a colour
      ;; name into a pixel, loading a font, and so on. None of that
      ;; applies to a terminal - the realization is `(schemacs editor
      ;; xfaces)''s - so this records the value, which is what the rest of
      ;; `faces.el' reads.
      ;;--------------------------------------------------------------
      (let ((face (check-face face)))
        (let loop ((rest (*face-attributes*)) (acc '()))
          (cond
           ((null? rest) (*face-attributes* (reverse acc)))
           ((eq? (caar rest) face)
            ;; Carry on round the loop rather than storing here: storing
            ;; mid-walk would keep only the faces seen so far and drop
            ;; every face after this one.
            (loop (cdr rest)
                  (cons (cons face (plist-put (cdar rest) attribute value))
                        acc)))
           (else (loop (cdr rest) (cons (car rest) acc)))))
        value))

    (define (plist-put plist key value)
      ;; PLIST with KEY set to VALUE: the entry replaced if it is there,
      ;; added at the front if not - which is what `setq' on a face
      ;; attribute does.
      ;;--------------------------------------------------------------
      (let loop ((rest plist) (acc '()) (found #f))
        (cond
         ((not (and (pair? rest) (pair? (cdr rest))))
          (if found
              (append (reverse acc) rest)
              (cons key (cons value plist))))
         ((eq? (car rest) key)
          (loop (cddr rest) (cons value (cons key acc)) #t))
         (else (loop (cddr rest) (cons (cadr rest) (cons (car rest) acc)) found)))))

    (define *frame-garbage-function* (make-parameter #f))
    ;; ^ GNU Emacs's `realize_face` ends its "remove the former face"
    ;; branch with `SET_FRAME_GARBAGED (cache->f)` (`xfaces.c:6252`):
    ;; replacing a face's realization means **every pixel the old one put
    ;; on the screen is stale**, and some of those pixels are under no
    ;; glyph at all. The C reaches the frame through the face cache; this
    ;; library is below `frame.scm`, so the call goes through this seam as
    ;; `frame-set-background-mode` does. FRAME is the frame the change was
    ;; made for, `#f` for every frame - which is Emacs's `FRAME = nil`.
    ;;
    ;; **Without it a retheme left every blank row its old colour.** A
    ;; window-system frame's blank row carries no glyphs (the backend
    ;; paints the remainder at draw time - see `build-blank-row!`), so
    ;; `row_equal_p` finds it equal to what was drawn, skips it, and the
    ;; old background stays on the surface. Measured on an offscreen Gtk
    ;; frame: after setting `default`'s background black, a pixel in a
    ;; text row read (0 0 0) and one in a blank row read (255 255 255) -
    ;; the old white - until the frame was garbaged, after which both read
    ;; the new colour. Emacs never sees it because it garbages here.

    (define *frame-background-mode-function* (make-parameter #f))
    ;; ^ The seam `Fset_face_attribute''s background-colour branch is
    ;; (`xfaces.c:3902'): "Changing the background color might change
    ;; the background mode, so that we have to load new defface specs.
    ;; Call frame-set-background-mode to do that." The C reaches the
    ;; Lisp through `calln' - one obarray - which a Scheme library
    ;; below `frame.scm' cannot; the hook parameter is this tree's
    ;; shape for it (`buffer.scm''s `*buffer-visited-file-modtime-
    ;; function*' is the same arrangement). `frame.scm' installs
    ;; `frame-set-background-mode' as the value, and nobody below
    ;; knows a frame exists.

    (define (%set-face-attribute-1 face frame args)
      ;; The attribute-application half of `set-face-attribute', without
      ;; the `face-modified' mark - the mark is `set-face-attribute''s
      ;; own and only for a new-frame-default change, while a *per-frame*
      ;; realization (`face-spec-recalc') must leave it alone
      ;; (`faces.el:865': `(if (memq where '(0 t)) (put ...))', where a
      ;; frame argument makes `where' non-nil). This tree's faces are one
      ;; frame's worth, so `face-spec-set-2' - Emacs's per-frame caller -
      ;; passes `#f' for the frame as it always has.
      ;;
      ;; **A background change on `default' recomputes the background
      ;; mode**, which is the C's branch - the face-spec branches
      ;; testing `(background dark)' and `(background light)' are only
      ;; as right as that answer, and a theme that sets the default
      ;; face's background has changed them all.
      ;;--------------------------------------------------------------
      (let ((background-changed #f))
        (let loop ((rest args))
          (cond
           ((not (and (pair? rest) (pair? (cdr rest)))) face)
           (else
            (when (and (eq? face 'default)
                       (eq? (car rest) ':background)
                       (not (equal? (cadr rest)
                                    (face-attribute 'default ':background))))
              (set! background-changed #t))
            (internal-set-lisp-face-attribute face (car rest) (cadr rest))
            (loop (cddr rest)))))
        (when (and background-changed (*frame-background-mode-function*))
          ((*frame-background-mode-function*) #f))
        ;; "The face changed, so no cached glyph matrix can be trusted" -
        ;; `xfaces.c:801` - **and the frame is repainted**, which is
        ;; `realize_face`'s `SET_FRAME_GARBAGED` (`:6252`). The two are
        ;; not the same thing: the flag rebuilds every window's rows, and
        ;; the garbage repaints the pixels no row of ours covers - a
        ;; window-system frame's blank rows among them.
        (set-windows-or-buffers-changed! #t)
        (when (*frame-garbage-function*)
          ((*frame-garbage-function*) frame)))
      face)

    (define (set-face-background face color . args)
      ;; GNU Emacs's `set-face-background' (`faces.el:970`).
      ;;
      ;; Its interactive form needs `read-face-and-attribute' (and through
      ;; it the help-fns face reader), which is not carried in this
      ;; library; the programmatic body is Emacs's.  Pulse uses this.
      ;;--------------------------------------------------------------
      (let ((frame (if (pair? args) (car args) #f)))
        (set-face-attribute face frame ':background
                            (if (or (not color) (null? color))
                                *undefined-face-attribute*
                                color))))

    (define (set-face-foreground face color . args)
      ;; GNU Emacs's `set-face-foreground' (`faces.el:980`), without the
      ;; interactive spec for the same reason as `set-face-background'.
      ;;--------------------------------------------------------------
      (let ((frame (if (pair? args) (car args) #f)))
        (set-face-attribute face frame ':foreground
                            (if (or (not color) (null? color))
                                *undefined-face-attribute*
                                color))))

    (define (set-face-underline face underline . args)
      ;; GNU Emacs's `set-face-underline' (`faces.el:1002`), programmatic
      ;; body only.
      ;;--------------------------------------------------------------
      (let ((frame (if (pair? args) (car args) #f)))
        (set-face-attribute face frame ':underline underline)))

    (define (set-face-inverse-video face inverse-video-p . args)
      ;; GNU Emacs's `set-face-inverse-video' (`faces.el:1020`),
      ;; programmatic body only.
      ;;--------------------------------------------------------------
      (let ((frame (if (pair? args) (car args) #f)))
        (set-face-attribute face frame ':inverse-video inverse-video-p)))

    (define (set-face-extend face extend-p . args)
      ;; GNU Emacs's `set-face-extend' (`faces.el:1059`), programmatic
      ;; body only.
      ;;--------------------------------------------------------------
      (let ((frame (if (pair? args) (car args) #f)))
        (set-face-attribute face frame ':extend extend-p)))

    (define (set-face-attribute face frame . args)
      ;; GNU Emacs's `set-face-attribute': set attributes of FACE. ARGS is
      ;; the plist, as it is in Elisp; FRAME is the frame the change is
      ;; made for - `#f` for all of them - and it is consulted when the
      ;; frames are told to repaint, below. The attributes themselves
      ;; are one set here (see the header).
      ;;
      ;; `faces.el:867': "If we set the new-frame defaults, this face is
      ;; modified outside Custom" - `(memq where '(0 t))', where a nil
      ;; FRAME is `where' 0. A frame's own realization does not count,
      ;; and `face-spec-set-2' goes through `%set-face-attribute-1' for
      ;; that half.
      ;;--------------------------------------------------------------
      (when (or (not frame) (eq? frame #t))
        (put (or (get face 'face-alias) face) 'face-modified #t))
      (%set-face-attribute-1 face frame args))

    (define (face-spec-set-2 face face-attrs)
      ;; GNU Emacs's `face-spec-set-2': apply the attribute plist
      ;; FACE-ATTRS to FACE. Emacs filters out attributes the terminal
      ;; cannot express via `face-x-resources'; that is step C's job here,
      ;; so all of them are applied. Emacs passes the frame being
      ;; realized; this tree has one set of attributes, so the frame is
      ;; `#f' (all frames) and the `face-modified' half of
      ;; `set-face-attribute' is skipped - see `%set-face-attribute-1'.
      ;;--------------------------------------------------------------
      (if face-attrs
          (%set-face-attribute-1 face #f face-attrs)
          #f))

    (define (face-spec-reset-face face)
      ;; GNU Emacs's `face-spec-reset-face' (`faces.el:1652'): "Reset all
      ;; attributes of FACE on FRAME to unspecified", with one exception,
      ;; which is the Elisp's own:
      ;;
      ;;   (if (eq face 'default)
      ;;       ;; For the default face, avoid making any attribute
      ;;       ;; unspecified.  Instead, set attributes to default values
      ;;       ;; (see also realize_default_face in xfaces.c).
      ;;       (append
      ;;        '(:underline nil :overline nil :strike-through nil
      ;;          :box nil :inverse-video nil :stipple nil :inherit nil
      ;;          :extend nil)
      ;;        (when (fboundp 'display-graphic-p)
      ;;          (unless (display-graphic-p frame)
      ;;            `(:family "default" :foundry "default" :width normal
      ;;              :height 1 :weight normal :slant normal
      ;;              :foreground ,(if (frame-parameter nil 'reverse)
      ;;                               "unspecified-bg" "unspecified-fg")
      ;;              :background ,(if (frame-parameter nil 'reverse)
      ;;                               "unspecified-fg" "unspecified-bg")))))
      ;;     ;; For all other faces, unspecify all attributes.
      ;;     face--attributes-unspecified)
      ;;
      ;; **The `default' branch is what keeps a `:height' alive.** On a
      ;; graphic frame the Elisp names no `:height', so the one the
      ;; frame's font gave it - `set_lface_from_font' (`xfaces.c:2211'),
      ;; `pgtk-ensure-font!' here - survives a theme load; on a terminal
      ;; it is pinned to 1, which is `realize_default_face''s non-window
      ;; branch (`xfaces.c:6088'). Both measured on Emacs 31.1:
      ;; `(face-attribute 'default :height)' is 113 before and after
      ;; `(load-theme 'wombat t)' under pgtk, and 1 under `emacs -nw'.
      ;; This used to wipe the whole plist, so a theme load left the
      ;; height `unspecified' - and the omarchy port's guard, which reads
      ;; exactly that attribute, warned and fell back to its own size.
      ;;
      ;; The reset goes through the attribute setter rather than
      ;; writing the table, which is the Elisp's `apply' and is what
      ;; puts the background through the background-mode hook. It is
      ;; `%set-face-attribute-1' and not `set-face-attribute' for the
      ;; `face-spec-set-2' reason: a realization is a *frame's* change,
      ;; which does not mark the face "modified outside Customize"
      ;; (`faces.el:867') - `face-spec-recalc' calls this for every
      ;; face at startup, and marking them all made `customize-face'
      ;; report "CHANGED outside Customize" for every untouched face.
      ;;
      ;; Three departures, all of them about the frame this tree does not
      ;; have: there is no `reverse' frame parameter (nothing iconifies
      ;; or reverses), so the ordinary pair is used; `display-graphic-p'
      ;; is `*window-system*' for its one frame; and the `default' branch
      ;; runs only when a display exists at all, because the values it
      ;; writes describe a *frame* and a library loaded before any front
      ;; end has opened one would otherwise pin a terminal's stock height
      ;; into the single set of attributes a GUI frame later inherits -
      ;; measured: a GTK editor opened its font at a tenth of a point and
      ;; the omarchy port warned "height is 1" and fell back to 110.
      ;;--------------------------------------------------------------
      (let ((face (check-face face)))
        (if (and (eq? face 'default) (current-display))
            (%set-face-attribute-1 face #f
                   (append
                    '(:underline #f :overline #f :strike-through #f :box #f
                      :inverse-video #f :stipple #f :inherit #f :extend #f)
                    (if (*window-system*)
                        '()
                        '(:family "default" :foundry "default"
                          :width normal :height 1
                          :weight normal :slant normal
                          :foreground "unspecified-fg"
                          :background "unspecified-bg"))))
            (%set-face-attribute-1 face #f
                   (let loop ((rest *face-attribute-name-alist*) (acc '()))
                     (if (null? rest)
                         (reverse acc)
                         (loop (cdr rest)
                               (cons *undefined-face-attribute*
                                     (cons (caar rest) acc)))))))
        face))

    ;;----------------------------------------------------------------
    ;; Specs, and how they become attributes

    (define *face-specs*
      ;; GNU Emacs's `face-defface-spec' symbol property: the spec
      ;; `defface' gave each face, which `face-spec-recalc' realizes.
      ;;--------------------------------------------------------------
      (make-parameter '()))

    (define *face-override-specs*
      ;; GNU Emacs's `face-override-spec': a spec set *after* the
      ;; defface one, which overrides it entirely. `face-spec-set' sets
      ;; this by default, which is what Custom and user code want.
      ;;--------------------------------------------------------------
      (make-parameter '()))

    (define *face-documentation*
      (make-parameter '()))

    (define (face-defface-spec face)
      ;; GNU Emacs's `face-defface-spec': the spec `defface' gave FACE.
      ;;--------------------------------------------------------------
      (let ((entry (assq face (*face-specs*)))) (and entry (cdr entry))))

    (define (face-override-spec face)
      ;; GNU Emacs's `face-override-spec'.
      ;;--------------------------------------------------------------
      (let ((entry (assq face (*face-override-specs*)))) (and entry (cdr entry))))

    (define (face-documentation face)
      ;; GNU Emacs's `face-documentation'.
      ;;--------------------------------------------------------------
      (let ((entry (assq (check-face face) (*face-documentation*))))
        (and entry (cdr entry))))

    (define (face-spec-recalc face)
      ;; GNU Emacs's `face-spec-recalc' (`faces.el:1726'): realize FACE
      ;; again from its specs - reset it, then apply the enabled themes'
      ;; specs, then the defface spec's chosen branch (only when no theme
      ;; matched), then the override spec's.
      ;;
      ;; The theme step is the one this tree was missing, and it is
      ;; Emacs's own shape: each face's `theme-face' property is a list
      ;; of `(THEME SPEC)', the first element of which is the theme
      ;; enabled most recently (`enable-theme' conses onto it), so the
      ;; records are walked in reverse - earliest theme first - and the
      ;; first branch that matches this display wins. A theme's spec
      ;; *overrides* the defface spec entirely rather than inheriting
      ;; from it - `faces.el:1752` - with the one exception of `:extend',
      ;; which is taken from the defface spec when the theme left it
      ;; unspecified.
      ;;
      ;; Emacs walks frames and consults X resources; here there is one
      ;; frame's worth of faces and no X, which leaves these steps.
      ;;--------------------------------------------------------------
      (let* ((face (check-face face))
             (no-match 0)
             (defface-attrs
              (lambda ()
                (face-spec-choose (face-defface-spec face)))))
        (face-spec-reset-face face)
        ;; (theme and user customization)
        (let* ((theme-faces (or (get face 'theme-face) '()))
               (theme-face-applied
                ;; **Every matching theme is applied, in order - not
                ;; the first one that matches.** Emacs's `dolist' over
                ;; the reversed records calls `face-spec-set-2' for each
                ;; record whose spec matches, so the *last* one applied
                ;; (the most recently enabled theme) has the final say.
                ;; Stopping at the first match gave the earliest theme
                ;; precedence and made every later `load-theme' a no-op
                ;; on any face an earlier theme had set - the "first
                ;; theme load works, later ones do nothing" report.
                (let walk ((rest (reverse theme-faces)) (applied #f))
                  (if (null? rest)
                      applied
                      (let ((attrs (face-spec-choose (cadr (car rest))
                                                     #f no-match)))
                        (if (eq? attrs no-match)
                            (walk (cdr rest) applied)
                            (begin
                              (face-spec-set-2 face attrs)
                              (walk (cdr rest) #t))))))))
          ;; (defface default spec) - only when no theme's spec matched.
          (unless theme-face-applied
            (face-spec-set-2 face (defface-attrs)))
          ;; :extend is inherited from the defface spec even when a
          ;; theme's spec matched, which is `faces.el:1757''s pair of
          ;; branches: the C's `default-attrs' is the defface spec's
          ;; chosen branch, a plist, and `plist-member' is what finds
          ;; `:extend' in it.
          (when (and theme-face-applied
                     (eq? *undefined-face-attribute*
                          (face-attribute face ':extend)))
            (let ((tail (plist-member (defface-attrs) ':extend)))
              (and tail (face-spec-set-2 face (list ':extend (cadr tail))))))
          ;; defface override spec
          (face-spec-set-2 face (face-spec-choose (face-override-spec face))))
        ;; a spec was chosen, so the face's appearance may have moved -
        ;; `xfaces.c:3110`'s `windows_or_buffers_changed`
        (set-windows-or-buffers-changed! #t)
        face))

    (define (face-spec-set face spec . args)
      ;; GNU Emacs's `face-spec-set' (`faces.el:1678'): SPEC becomes one
      ;; of FACE's specs, and FACE is realized again.
      ;;
      ;; SPEC-TYPE names which spec, with Emacs's meanings: nil (the
      ;; common case) is the override spec; `customized-face' and
      ;; `saved-face' are the custom specs; `face-defface-spec' is the
      ;; default; `reset' clears the customized and override specs.
      ;;
      ;; **The defface and override specs are stored in this library's
      ;; two tables**, not as `face-defface-spec'/`face-override-spec'
      ;; symbol properties - `face-defface-spec` and
      ;; `face-override-spec` are accessors here. The custom specs are
      ;; symbol properties, as in Emacs (`custom-face-*` reads them with
      ;; `get`).
      ;;--------------------------------------------------------------
      (let ((face (if (get face 'face-alias)
                      (get face 'face-alias)
                      (check-face face)))
            (spec-type (or (and (pair? args) (car args))
                           'face-override-spec)))
        (cond
         ((eq? spec-type 'face-defface-spec)
          (*face-specs* (cons (cons face spec) (*face-specs*))))
         ((eq? spec-type 'face-override-spec)
          (*face-override-specs* (cons (cons face spec)
                                       (*face-override-specs*))))
         ((memq spec-type '(customized-face saved-face))
          (put face spec-type spec))
         (else #f))
        (cond
         ((memq spec-type '(reset saved-face))
          (put face 'customized-face #f))
         (else #f))
        ;; Setting the face spec via Custom empties out any override
        ;; spec, similar to how setting a variable via Custom changes
        ;; its values.
        (when (memq spec-type '(customized-face saved-face reset))
          (put face 'face-override-spec #f)
          (*face-override-specs* (cons (cons face #f)
                                       (*face-override-specs*))))
        ;; If we reset the face based on its custom spec, it is
        ;; unmodified as far as Custom is concerned.
        (unless (eq? face 'face-override-spec)
          (put face 'face-modified #f))
        (make-face face)
        (face-spec-recalc face)
        face))

    (define (custom-declare-face face spec docstring . attrs)
      ;; GNU Emacs's `custom-declare-face' (`cus-face.el:32'), which
      ;; `defface' expands into: define the face, record its defface spec
      ;; and its documentation, handle its keywords, and realize it.
      ;;
      ;; **"Realize" means against a *frame*, and a `defface' the
      ;; libraries run while they load has none yet.** `face-spec-set'
      ;; ends `(dolist (frame (frame-list)) (face-spec-recalc face
      ;; frame))', and this library is loaded before any front end opens
      ;; a display - where Emacs is never in that position, because
      ;; `faces.el' is loaded during the dump and the first frame exists
      ;; before any user-visible `defface' runs. `face-spec-reset-face'
      ;; is the one place that matters, since its `default' branch pins
      ;; a *terminal frame's* stock values (`:height 1' among them); it
      ;; asks `(current-display)' - "is there a frame at all?" - and
      ;; leaves the face unspecified when the answer is no. The frames'
      ;; own initialization recalcs every face when the display opens
      ;; (`initialize-pgtk-faces!', `initialize-display-faces!'), which
      ;; is what a real `frame-list' would have pointed at.
      ;;
      ;; **ATTRS are the `defface' keywords** - `:group', `:version',
      ;; `:package-version' - which `custom-handle-all-keywords' records
      ;; on the face symbol, as the C does. Emacs's `unless' guard is
      ;; kept: a face that already has a defface spec (a library loaded
      ;; twice) keeps the first declaration's spec, docstring and
      ;; keywords.
      ;;--------------------------------------------------------------
      (when (and docstring (not (string? docstring)))
        (error "Invalid (or missing) doc string ~a" docstring))
      (unless (face-defface-spec face)
        (make-face face)
        (face-spec-set face spec 'face-defface-spec)
        (when docstring
          (*face-documentation*
           (cons (cons face docstring) (*face-documentation*))))
        (custom-handle-all-keywords face attrs 'custom-face)
        (for-each (lambda (hook) (hook)) (*custom-declare-variable-hook*)))
      face)

    (define (defface face spec docstring . attrs)
      ;; GNU Emacs's `defface'. Emacs's is a macro, because the spec is
      ;; quoted Elisp that has to survive compilation; a spec here is
      ;; already data, so this is the function the macro expands to.
      ;;--------------------------------------------------------------
      (apply custom-declare-face face spec docstring attrs))

    ;;----------------------------------------------------------------
    ;; The standard faces
    ;;
    ;; Taken from GNU Emacs's `faces.el' (and `isearch.el' for the two
    ;; search faces) and converted, rather than retyped, so that the
    ;; specs are the ones Emacs ships - including the `(min-colors 88)'
    ;; and `(background light/dark)' branches that a small or
    ;; monochrome terminal falls through to the `(t ...)' branch of.

    (defface 'default
          '((#t #f))
          "Basic default face.")

    (defface 'bold
          '((#t :weight bold))
          "Basic bold face.")

    (defface 'italic
          '((((supports :slant italic)) :slant italic) (((supports :underline #t)) :underline #t :slant italic) (#t :slant italic))
          "Basic italic face.")

    (defface 'underline
          '((((supports :underline #t)) :underline #t) (((supports :weight bold :underline #t)) :weight bold) (#t :underline #t))
          "Basic underlined face.")

    (defface 'mode-line-active
          '((#t :inherit mode-line))
          "Face for the selected mode line.
This inherits from the `mode-line` face.")

    (defface 'mode-line-highlight
          '((((supports :box t) (class color grayscale) (min-colors 88)
              (background light))
             :box (:line-width 2 :color "grey40" :style released-button))
            (((supports :box t) (class color grayscale) (min-colors 88)
              (background dark))
             :box (:line-width 2 :color "grey80" :style released-button))
            (#t :inherit highlight))
          "Basic mode line face for highlighting.")

    (defface 'mode-line-buffer-id
          '((#t (:weight bold)))
          "Face used for buffer identification parts of the mode line.")

    (defface 'mode-line-emphasis
          '((#t (:weight bold)))
          "Face used to emphasize certain mode line features.
Use the face `mode-line-highlight' for features that can be selected.")

    (defface 'mode-line
          '((((class color grayscale) (min-colors 88) (background light)) :box (:line-width -1 :style released-button) :background "grey75" :foreground "black") (((class color grayscale) (min-colors 88) (background dark)) :box (:line-width -1 :style released-button) :background "grey20" :foreground "white") (#t :inverse-video #t))
          "Face for the mode lines as well as header lines.
    See `mode-line-active' and `mode-line-inactive' for the faces
    used on mode lines.")

    (defface 'mode-line-inactive
          '((default :inherit mode-line) (((class color grayscale) (min-colors 88) (background light)) :weight light :box (:line-width -1 :color "grey75" :style #f) :foreground "grey20" :background "grey90") (((class color grayscale) (min-colors 88) (background dark)) :weight light :box (:line-width -1 :color "grey40" :style #f) :foreground "grey80" :background "grey30"))
          "Basic mode line face for non-selected windows.")

    (defface 'vertical-border
          '((((type tty)) :inherit mode-line-inactive))
          "Face used for vertical window dividers on ttys.")

    (defface 'scroll-bar
          '((#t #f))
          "Basic face for the scroll bar colors under X.")

    (defface 'header-line
          '((default :inherit mode-line) (((type tty)) :inverse-video #f :underline #t) (((class color grayscale) (background light)) :background "grey90" :foreground "grey20" :box #f) (((class color grayscale) (background dark)) :background "grey20" :foreground "grey90" :box #f) (((class mono) (background light)) :background "white" :foreground "black" :inverse-video #f :box #f :underline #t) (((class mono) (background dark)) :background "black" :foreground "white" :inverse-video #f :box #f :underline #t))
          "Basic header-line face.")

    ;;--------------------------------------------------------------
    ;; The tab line's faces. `tab-line' and its two selection variants
    ;; are `faces.el:3018-3050'; the nine `tab-line-tab-*' and
    ;; `tab-line-highlight' faces are `tab-line.el:67-154'. A tab's own
    ;; face is a text property on the string `tab-line-format' builds,
    ;; and `draw-mode-line!` draws runs of them.
    ;;--------------------------------------------------------------
    ;; The tab bar's faces. `tab-bar' is `faces.el:3018`'s, and the five
    ;; `tab-bar-tab-*`/`tab-bar-tab-highlight` faces are `tab-bar.el`'s
    ;; - which is where `tab-line.el`'s nine live too, so they are read
    ;; here for the same reason: a face must exist before any frame
    ;; draws it.
    ;;--------------------------------------------------------------
    (defface 'tab-bar
          '((((class color) (min-colors 88) (background light)) :inherit variable-pitch :background "grey85" :foreground "black") (((class color) (min-colors 88) (background dark)) :inherit variable-pitch :background "grey20" :foreground "white") (((class mono)) :background "grey") (#t :inverse-video #t))
          "Tab bar face.")

    (defface 'tooltip
          '((((class color)) :background "lightyellow" :foreground "black" :inherit variable-pitch) (t :inherit variable-pitch))
          "Face for tooltips.
When using the GTK toolkit, NS, or Haiku, this face will only
be used if `use-system-tooltips' is nil.")

    (defface 'tab-bar-tab
          '((default :inherit tab-bar) (((class color) (min-colors 88) (background light)) :box (:line-width 1 :style released-button)) (((class color) (min-colors 88) (background dark)) :box (:line-width 1 :style released-button) :background "grey40" :foreground "white") (#t :inverse-video nil))
          "Tab bar face for selected tab.")

    (defface 'tab-bar-tab-inactive
          '((default :inherit tab-bar-tab) (((class color) (min-colors 88) (background light)) :background "grey75") (((class color) (min-colors 88) (background dark)) :background "grey20") (#t :inverse-video #t))
          "Tab bar face for non-selected tab.")

    (defface 'tab-bar-tab-group-current
          '((#t :inherit tab-bar-tab :box #f :weight bold))
          "Tab bar face for current group tab.")

    (defface 'tab-bar-tab-group-inactive
          '((#t :inherit (shadow tab-bar-tab-inactive)))
          "Tab bar face for inactive group tab.")

    (defface 'tab-bar-tab-ungrouped
          '((#t :inherit (shadow tab-bar-tab-inactive)))
          "Tab bar face for ungrouped tab when tab groups are used.")

    (defface 'tab-bar-tab-highlight
          '((((class color) (min-colors 88) (background light)) :box (:line-width 1 :style released-button) :background "grey85" :foreground "black") (((class color) (min-colors 88) (background dark)) :box (:line-width 1 :style released-button) :background "grey40" :foreground "white") (#t :inverse-video nil))
          "Tab bar face for highlighting.")

    (defface 'tab-line
          '((((class color) (min-colors 88) (background light)) :inherit variable-pitch :height 0.9 :background "grey85" :foreground "black") (((class color) (min-colors 88) (background dark)) :inherit variable-pitch :height 0.9 :background "grey20" :foreground "white") (((class mono)) :background "grey") (#t :inverse-video #t))
          "Basic tab line face.")

    (defface 'tab-line-active
          '((#t :inherit tab-line))
          "Face for the selected tab line.")

    (defface 'tab-line-inactive
          '((#t :inherit tab-line))
          "Basic tab line face for non-selected windows.")

    (defface 'tab-line-tab
          '((default :inherit tab-line) (((class color) (min-colors 88) (background light)) :box (:line-width 1 :style released-button)) (((class color) (min-colors 88) (background dark)) :box (:line-width 1 :style released-button) :background "grey40" :foreground "white") (t :inverse-video nil))
          "Tab line face for selected tab.")

    (defface 'tab-line-tab-inactive
          '((default :inherit tab-line-tab) (((class color) (min-colors 88) (background light)) :background "grey75") (((class color) (min-colors 88) (background dark)) :background "grey20") (t :inverse-video t))
          "Tab line face for non-selected tab.")

    (defface 'tab-line-tab-inactive-alternate
          '((#t :inherit tab-line-tab-inactive :background "grey65"))
          "Alternate face for inactive tab-line tabs.")

    (defface 'tab-line-tab-special
          '((default :weight bold) (((supports :slant italic)) :slant italic :weight normal))
          "Face for special (i.e. non-file-backed) tabs.")

    (defface 'tab-line-tab-modified
          '((#t :inherit font-lock-doc-face))
          "Face for modified tabs.")

    (defface 'tab-line-tab-group
          '((#t :inherit tab-line :box #f))
          "Face for group tabs.")

    (defface 'tab-line-tab-current
          '((default :inherit tab-line-tab) (((class color) (min-colors 88) (background light)) :background "grey85") (((class color) (min-colors 88) (background dark)) :background "grey40"))
          "Tab line face for tab with current buffer in selected window.")

    ;; faces.el's `fixed-pitch' and `help-key-binding' (`:2476', `:3068').
    ;; The second names the first in `:inherit', which is why both land
    ;; together - `substitute-command-keys' puts the face on the key
    ;; descriptions it substitutes, and a help buffer draws them.
    (defface 'fixed-pitch
          '((t :family "Monospace"))
          "The basic fixed-pitch face.")

    (defface 'variable-pitch
          ;; Emacs's w32 arm (`faces.el:2487', the Arial workaround for
          ;; the splash screen) is not carried - there is no w32 build
          ;; here - so the `t' arm is the whole spec.
          '((t :family "Sans Serif"))
          "The basic variable-pitch face.")

    (defface 'help-key-binding
          '((((class color) (min-colors 88) (background light))
             :background "grey96" :foreground "DarkBlue"
             :box (:line-width (-1 . -1) :color "grey80")
             :inherit fixed-pitch)
            (((class color) (min-colors 88) (background dark))
             :background "grey19" :foreground "LightBlue"
             :box (:line-width (-1 . -1) :color "grey35")
             :inherit fixed-pitch)
            (((class color grayscale) (background light)) :background "grey90"
             :inherit fixed-pitch)
            (((class color grayscale) (background dark)) :background "grey25"
             :inherit fixed-pitch)
            (t :background "grey90" :inherit fixed-pitch))
          "Face for keybindings in *Help* buffers.

This face is added by `substitute-command-keys', which see.")

    ;; `help.el:364`'s `help-for-help-header` - "Face used for headers
    ;; in the `help-for-help' buffer" - placed here because this is where
    ;; the deffaces live; `help.scm` names it in the section titles.
    (defface 'help-for-help-header
          '((t :height 1.26))
          "Face used for headers in the `help-for-help' buffer.")

    ;; simple.el's `separator-line` (`simple.el:747`) - the line
    ;; `make-separator-line' draws and `describe-bindings` puts under
    ;; its column headings.
    (defface 'separator-line
          '((((type graphic) (background dark))
             :height 0.1 :background "#505050")
            (((type graphic) (background light))
             :height 0.1 :background "#a0a0a0")
            (((supports :strike-through #t))
             :foreground "ForestGreen" :strike-through #t)
            (#t
             :foreground "ForestGreen" :underline #t))
          "Face for separator lines.")

    (defface 'tab-line-highlight
          '((((class color) (min-colors 88) (background light)) :box (:line-width 1 :style released-button) :background "grey85" :foreground "black") (((class color) (min-colors 88) (background dark)) :box (:line-width 1 :style released-button) :background "grey40" :foreground "white") (t :inverse-video nil))
          "Tab line face for highlighting.")

    (defface 'tab-line-close-highlight
          '((#t :foreground "red"))
          "Tab line face for highlighting of the close button.")

    (defface 'region
          '((((class color) (min-colors 88) (background dark)) :background "blue3" :extend #t) (((class color) (min-colors 88) (background light)) :background "lightgoldenrod2" :extend #t) (((class color) (min-colors 16) (background dark)) :background "blue3" :extend #t) (((class color) (min-colors 16) (background light)) :background "lightgoldenrod2" :extend #t) (((class color) (min-colors 8)) :background "blue" :foreground "white" :extend #t) (((type tty) (class mono)) :inverse-video #t) (#t :background "gray" :extend #t))
          "Basic face for highlighting the region.")

    (defface 'secondary-selection
          '((((class color) (min-colors 88) (background light))
             :background "yellow1" :extend #t)
            (((class color) (min-colors 88) (background dark))
             :background "SkyBlue4" :extend #t)
            (((class color) (min-colors 16) (background light))
             :background "yellow" :extend #t)
            (((class color) (min-colors 16) (background dark))
             :background "SkyBlue4" :extend #t)
            (((class color) (min-colors 8))
             :background "cyan" :foreground "black" :extend #t)
            (#t :inverse-video #t))
          "Basic face for displaying the secondary selection.")

    ;;--------------------------------------------------------------
    ;; The TTY face and the three the terminal's menus are drawn with
    ;; (`faces.el:3035`, `:3130`). **Emacs 31's `menu` face has an
    ;; empty `x-toolkit` branch** - a GUI's menu bar is the toolkit's -
    ;; and the three `tty-menu-*` faces are what `tty_menu_activate`
    ;; looks up (`term.c:3635`). They were missing here because there
    ;; was no terminal menu to draw; `term.scm`'s menu now draws with
    ;; them.
    ;;--------------------------------------------------------------
    (defface 'menu
          '((((type tty)) :inverse-video #t) (((type x-toolkit))) (#t :inverse-video #t))
          "Basic face for the font and colors of the menu bar and popup menus.")

    (defface 'tty-menu-enabled-face
          '((((class color)) :foreground "yellow" :background "blue" :weight #t) (#t :weight #t))
          "Face for displaying enabled items in TTY menus.")

    (defface 'tty-menu-disabled-face
          '((((class color) (min-colors 16)) :foreground "lightgray" :background "blue") (((class color)) :foreground "white" :background "blue") (#t :inherit shadow))
          "Face for displaying disabled items in TTY menus.")

    (defface 'tty-menu-selected-face
          '((((class color)) :background "red") (#t :inverse-video #t))
          "Face for displaying the currently selected item in TTY menus.")

    (defface 'highlight
          '((((class color) (min-colors 88) (background light)) :background "darkseagreen2") (((class color) (min-colors 88) (background dark)) :background "darkolivegreen") (((class color) (min-colors 16) (background light)) :background "darkseagreen2") (((class color) (min-colors 16) (background dark)) :background "darkolivegreen") (((class color) (min-colors 8)) :background "green" :foreground "black") (#t :inverse-video #t))
          "Basic face for highlighting.")

    (defface 'tool-bar
          '((default
              :box (:line-width 1 :style released-button)
              :foreground "black")
            (((type x w32 ns pgtk android) (class color))
             :background "grey75")
            (((type x) (class mono))
             :background "grey"))
          "Basic tool-bar face.")

    (defface 'cursor
          '((((background light)) :background "black") (((background dark)) :background "white"))
          "Basic face for the cursor color under X.
Currently, only the `:background` attribute is meaningful; all
other attributes are ignored.  The cursor foreground color is
taken from the background color of the underlying text.

Note: Other faces cannot inherit from the cursor face.")

    (defface 'mouse '((#t #f))
          "Basic face for the mouse color under X.")

    (defface 'margin
          '((#t :inherit default))
          "Basic face for window margins (both left and right).
This face is used to customize the appearance of the margin areas."
          ;; GNU Emacs's `margin' (`faces.el:2934'), a standard basic face
          ;; new in 31.1.
          )

    (defface 'fringe
          '((((class color) (background light)) :background "grey95") (((class color) (background dark)) :background "grey10") (#t :background "gray"))
          "Basic face for the fringes to the left and right of windows under X.")

    (defface 'escape-glyph
          '((((background dark)) :foreground "cyan")
            ;; See the comment in minibuffer-prompt for the reason not to
            ;; use blue on MS-DOS.
            (((type pc)) :foreground "magenta")
            ;; red4 is too dark, but some say blue is too loud. brown
            ;; seems to work ok. -- rms.
            (#t :foreground "brown"))
          "Face for characters displayed as sequences using `^' or `\\'.")

    (defface 'homoglyph
          '((((background dark)) :foreground "cyan")
            (((type pc)) :foreground "magenta")
            (#t :foreground "brown"))
          "Face for lookalike characters.")

    (defface 'minibuffer-prompt
          '((((background dark)) :foreground "cyan") (((type pc)) :foreground "magenta") (#t :foreground "medium blue"))
          "Face for minibuffer prompts.
    By default, Emacs automatically adds this face to the value of
    `minibuffer-prompt-properties', which is a list of text properties
    used to display the prompt text.")

    (defface 'error
          '((default :weight bold) (((class color) (min-colors 88) (background light)) :foreground "Red1") (((class color) (min-colors 88) (background dark)) :foreground "Pink") (((class color) (min-colors 16) (background light)) :foreground "Red1") (((class color) (min-colors 16) (background dark)) :foreground "Pink") (((class color) (min-colors 8)) :foreground "red") (#t :inverse-video #t))
          "Basic face used to highlight errors and to denote failure.")

    (defface 'warning
          '((default :weight bold) (((class color) (min-colors 16)) :foreground "DarkOrange") (((class color)) :foreground "yellow"))
          "Basic face used to highlight warnings.")

    (defface 'success
          '((default :weight bold) (((class color) (min-colors 16) (background light)) :foreground "ForestGreen") (((class color) (min-colors 88) (background dark)) :foreground "Green1") (((class color) (min-colors 16) (background dark)) :foreground "Green") (((class color)) :foreground "green"))
          "Basic face used to indicate successful operation.")

    (defface 'shadow
          '((((class color grayscale) (min-colors 88) (background light)) :foreground "grey50") (((class color grayscale) (min-colors 88) (background dark)) :foreground "grey70") (((class color) (min-colors 8) (background light)) :foreground "green") (((class color) (min-colors 8) (background dark)) :foreground "yellow"))
          "Basic face for shadowed text.")

    (defface 'link
          '((((class color) (min-colors 88) (background light)) :foreground "RoyalBlue3" :underline #t) (((class color) (background light)) :foreground "blue" :underline #t) (((class color) (min-colors 88) (background dark)) :foreground "cyan1" :underline #t) (((class color) (background dark)) :foreground "cyan" :underline #t) (#t :inherit underline))
          "Basic face for unvisited links.")

    (defface 'link-visited
          '((default :inherit link)
            (((class color) (background light)) :foreground "magenta4")
            (((class color) (background dark)) :foreground "violet"))
          "Basic face for visited links.")

    (defface 'trailing-whitespace
          '((((class color) (background light)) :background "red1") (((class color) (background dark)) :background "red1") (#t :inverse-video #t))
          "Basic face for highlighting trailing whitespace.")

    (defface 'show-paren-match
          '((((class color) (background light)) :background "turquoise") (((class color) (background dark)) :background "steelblue3") (((background dark) (min-colors 4)) :background "grey50") (((background light) (min-colors 4)) :background "gray") (#t :inherit underline))
          "Face used for a matching paren.")

    (defface 'show-paren-match-expression
          '((#t :inherit show-paren-match))
          "Face used for a matching paren when highlighting the whole expression.
This face is used by `show-paren-mode'.")

    (defface 'show-paren-mismatch
          '((((class color)) (:foreground "white" :background "purple")) (#t (:inverse-video #t)))
          "Face used for a mismatching paren.")

    (defface 'isearch
          '((((class color) (min-colors 88) (background light)) (:background "magenta3" :foreground "lightskyblue1")) (((class color) (min-colors 88) (background dark)) (:background "palevioletred2" :foreground "brown4")) (((class color) (min-colors 16)) (:background "magenta4" :foreground "cyan1")) (((class color) (min-colors 8)) (:background "magenta4" :foreground "cyan1")) (#t (:inverse-video #t)))
          "Face for highlighting Isearch matches.")

    (defface 'isearch-fail
          '((((class color) (min-colors 88) (background light))
             (:background "RosyBrown1"))
            (((class color) (min-colors 88) (background dark))
             (:background "red4"))
            (((class color) (min-colors 16)) (:background "red"))
            (((class color) (min-colors 8)) (:background "red"))
            (((class color grayscale)) :foreground "grey")
            (#t (:inverse-video #t)))
          "Face for highlighting failed part in Isearch echo-area message.")

    (defface 'lazy-highlight
          '((((class color) (min-colors 88) (background light)) (:background "paleturquoise" :distant-foreground "black")) (((class color) (min-colors 88) (background dark)) (:background "paleturquoise4" :distant-foreground "white")) (((class color) (min-colors 16)) (:background "turquoise3" :distant-foreground "white")) (((class color) (min-colors 8)) (:background "turquoise3" :distant-foreground "white")) (#t (:underline #t)))
          "Face for lazy highlighting of matches other than the current one.
    Used in Isearch when `isearch-lazy-highlight' is non-nil,
    and in `query-replace' when `query-replace-lazy-highlight' is non-nil.")

    (defface 'completions-first-difference
          '((#t (:inherit bold)))
          "Face for the first character after point in completions.
    See also the face `completions-common-part'.")
    (defface 'completions-highlight
          '((#t (:inherit highlight)))
          "Default face for highlighting the current completion candidate.")
    (defface 'completions-common-part
          '((((class color) (min-colors 16) (background light)) :foreground "blue3") (((class color) (min-colors 16) (background dark)) :foreground "lightblue"))
          "Face for the parts of completions which matched the pattern.
    See also the face `completions-first-difference'.")

    ))
