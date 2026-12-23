(define-library (schemacs xfaces)
  ;; This library mirrors GNU Emacs's `xfaces.c`: the layer between the
  ;; faces `(schemacs faces)' describes and the pixels - or, here,
  ;; the terminal cells - they are drawn in.
  ;;
  ;; It does two things, and both are needed before anything can be drawn
  ;; with a face:
  ;;
  ;;   1. **Merging.** A face reaches text as the `face' property, which
  ;;      may name one face, give a property list, or list several faces.
  ;;      Turning that into one set of attributes is
  ;;      `merge_face_vectors' / `merge_face_ref', and the `:inherit'
  ;;      recursion in them is the part that matters: `faces.el''s
  ;;      `face-attribute' resolves `:inherit' only for attributes that
  ;;      are *relative*, so it is not the function a display can use.
  ;;   2. **Folding down.** A terminal can draw bold, italic, underline,
  ;;      strike-through, overline, inverse-video and two colours, and
  ;;      nothing else. `realize_tty_face' drops everything else - family,
  ;;      foundry, width, height, box, stipple - so that two faces
  ;;      differing only in their font are *one* face on a terminal. That
  ;;      is why the standard specs are written with `(min-colors N)'
  ;;      branches: the display's capabilities decide which branch is
  ;;      chosen, and the fold-down decides what is left of it.
  ;;
  ;; Not ported, with what each would need: the colour tables Emacs builds
  ;; from terminfo when the terminal is opened (`init_tty') and the
  ;; approximation it falls back on (`tty-color-approximate') - what is
  ;; here is the ANSI names, which is what a text terminal has;
  ;; `face_at_buffer_position' and the face cache (`lookup_face'), which
  ;; belong to the display (`xdisp.c') and are step D; and the X and
  ;; window-system half of the file, which has no meaning here.
  ;;
  ;; See FACES-PLAN.txt for the plan this library is a step of.

  (import
    (scheme base)
    (scheme char)
    (only (schemacs faces)
          *face-attributes* *undefined-face-attribute*
          font-weight-table font-slant-table
          ;; The seams this library installs: `defined-colors`,
          ;; `font-family-list` and the bitmap walk are functions
          ;; `faces.el` calls that need the display or the file system.
          *defined-colors-function*
          *font-family-list-function*
          *x-bitmap-file-path-files-function*
          x-bitmap-file-path)
    ;; The buffer's own `face-remapping-alist' - a buffer-local variable,
    ;; so its reader is the buffer's slot table (`buffer.c'). It is a
    ;; leaf below this library, which is what lets it be read here.
    (only (schemacs buffer) current-buffer buffer-local-value)
    ;; What a colour *name* means on this terminal - which is not its own
    ;; business, and lives where Emacs has it, in `tty-colors.el'.
    ;; `tty-color-alist` and `color-name-rgb-alist` are what
    ;; `defined-colors` answers with.
    (only (schemacs term tty-colors)
          tty-color-translate tty-color-alist tty-color-values
          tty-color-standard-values tty-color-canonicalize
          *color-name-rgb-alist*)
    ;; `(display-graphic-p FRAME)` and the default frame, for
    ;; `defined-colors` - `frame.scm` is above this library.
    (only (schemacs frame) display-graphic-p selected-frame)
    ;; The file-system half of `face-valid-attribute-values`'
    ;; `:stipple` walk over `x-bitmap-file-path`: Emacs's `(and
    ;; (file-readable-p dir) (file-directory-p dir) (directory-files dir
    ;; 'full))` per directory, flattened by `nconc`.
    (only (schemacs fileio) file-readable-p file-directory-p)
    (only (schemacs diredc) directory-files)
    (only (schemacs fns) nconc)
    ;; `font-family-list` (`font.c:4442`), for the `:family` values of a
    ;; window-system frame.
    (only (schemacs font) font-family-list)
    ;; The realized-face registry (`FACE_FROM_ID` and `lookup_face`'s
    ;; cache, which live in dispnew here) for `smaller_face` and
    ;; `face_with_height` (`xfaces.c:5296`, `:5355`).
    (only (schemacs dispnew)
          lookup-face realized-face-attributes face-metrics)
    ;; `(inexact->exact (truncate ...))' for a resolved relative height.
    (only (guile) inexact->exact))

  (export
   attribute-value
   attributes-set
   face-attributes-empty
   face-realized-attributes
   merge-face-ref
   merge-face-vectors
   map-tty-color
   realize-tty-face
   tty-capable-p
   tty-slant-number
   tty-weight-number
   *face-attribute-names*
   *tty-slant-table*
   *tty-weight-table*
   defined-colors
   color-values
   face-with-height
   smaller-face
   face-absolute-height
   )

  (begin


    ;;----------------------------------------------------------------
    ;; Merging faces

    (define *face-attribute-names*
      ;; The attributes, in the order Emacs's `LFACE_*_INDEX' puts them.
      ;; The order matters because a merge walks them in it, so that an
      ;; earlier attribute cannot be overwritten by a later one from the
      ;; same face.
      ;;--------------------------------------------------------------
      '(:family :foundry :width :height :weight :slant :underline
                :overline :extend :strike-through :box :inverse-video
                :foreground :background :stipple :inherit))

    (define (face-realized-attributes face)
      ;; The attributes a face has been given, as a plist, or the empty
      ;; list when it has none. This is Emacs's `lface', the vector
      ;; `merge_face_vectors' works on.
      ;;--------------------------------------------------------------
      (let ((entry (assq face (*face-attributes*)))) (if entry (cdr entry) '())))

    (define (face-attributes-empty)
      ;; A set of attributes with nothing specified - the vector
      ;; `merge_face_vectors' starts from.
      ;;--------------------------------------------------------------
      '())

    (define (attribute-value attrs attribute)
      ;; ATTRIBUTE's value in ATTRS, or `unspecified' when absent.
      ;;--------------------------------------------------------------
      (let loop ((rest attrs))
        (cond ((not (and (pair? rest) (pair? (cdr rest))))
               *undefined-face-attribute*)
              ((eq? (car rest) attribute) (cadr rest))
              (else (loop (cddr rest))))))

    (define (attributes-set attrs attribute value)
      ;; ATTRS with ATTRIBUTE set to VALUE.
      ;;--------------------------------------------------------------
      (let loop ((rest attrs) (acc '()) (found #f))
        (cond
         ((not (and (pair? rest) (pair? (cdr rest))))
          (if found (reverse acc) (cons attribute (cons value attrs))))
         ((eq? (car rest) attribute)
          (loop (cddr rest) (cons value (cons attribute acc)) #t))
         (else (loop (cddr rest) (cons (cadr rest) (cons (car rest) acc)) found)))))

    (define (merge-face-vectors from to)
      ;; GNU Emacs's `merge_face_vectors': merge FROM's attributes into
      ;; TO, answering the merged set.
      ;;
      ;; FROM's `:inherit' is merged *first*, so that a face's own
      ;; attributes override what it inherits from - and that recursion is
      ;; the whole point of the function, because `faces.el''s
      ;; `face-attribute' does not do it for attributes that are not
      ;; relative. This is the function the display reads faces with.
      ;;--------------------------------------------------------------
      (let* ((inherit (attribute-value from ':inherit))
             (to (if (and (not (eq? inherit *undefined-face-attribute*))
                          inherit)
                     (merge-face-ref inherit to)
                     to)))
        (let loop ((names *face-attribute-names*) (to to))
          (cond
           ((null? names) to)
           (else
            (let ((value (attribute-value from (car names))))
              (loop (cdr names)
                    (cond
                     ((eq? value *undefined-face-attribute*) to)
                     ((eq? (car names) ':height)
                      ;; A relative height scales what it merges into, and
                      ;; the answer is ABSOLUTE - Emacs's
                      ;; `merge_face_heights' (`xfaces.c:2253') makes a
                      ;; fixnum of "relative X absolute". Leaving the
                      ;; product a flonum makes it look *relative* to
                      ;; whoever reads it next, and the renderer then
                      ;; scales it again.
                      (let ((was (attribute-value to ':height)))
                        (attributes-set
                         to ':height
                         (if (and (real? value) (inexact? value) (real? was)
                                  (not (eq? was *undefined-face-attribute*)))
                             (inexact->exact (truncate (* value was)))
                             value))))
                     (else (attributes-set to (car names) value))))))))))

    (define (attributes-remove attrs attribute)
      ;; ATTRS without ATTRIBUTE. Used where C's `font_clear_prop`
      ;; drops the `:font` attribute (`font.c:3118`); this tree has no
      ;; separate `:font` lface attribute, so it is normally a no-op.
      (let loop ((rest attrs) (acc '()))
        (cond ((not (and (pair? rest) (pair? (cdr rest))))
               (reverse acc))
              ((eq? (car rest) attribute)
               (loop (cddr rest) acc))
              (else (loop (cddr rest)
                          (cons (cadr rest) (cons (car rest) acc)))))))

    (define (default-face-absolute-height)
      ;; The default face's absolute `:height' - Emacs's
      ;; `f->lface[LFACE_HEIGHT_INDEX]` on the default face. The tree's
      ;; `default' face carries `:height' once the display has realized
      ;; it (pgtk-ensure-font! sets it from the frame font); a display
      ;; that never did (the headless test display) has the single
      ;; terminal character unit, 1.
      ;;--------------------------------------------------------------
      (let* ((attrs (merge-face-ref 'default (face-attributes-empty)))
             (h (attribute-value attrs ':height)))
        (if (and (integer? h) (exact? h)) h 1)))

    (define (face-absolute-height display face-id)
      ;; The absolute `:height' of realized face FACE-ID on DISPLAY.
      ;; Realized faces carry an absolute height; a face whose
      ;; attributes say none uses the default face's, as the C's
      ;; realized lface always holds a fixnum.
      ;;--------------------------------------------------------------
      (let* ((attrs (realized-face-attributes display face-id))
             (h (if attrs
                    (attribute-value attrs ':height)
                    *undefined-face-attribute*)))
        (cond
         ((and (integer? h) (exact? h)) h)
         ((real? h)
          (inexact->exact (truncate (* h (default-face-absolute-height)))))
         (else (default-face-absolute-height)))))

    (define (face-with-height display face-id height)
      ;; GNU Emacs's `face_with_height` (`xfaces.c:5355`): "Return a
      ;; face ... like the face with id FACE_ID ... but has height
      ;; HEIGHT." HEIGHT is the absolute `:height' value (in tenths of
      ;; a point, an exact integer); `font_clear_prop` clears the font
      ;; size attribute, which is the `:font' member here.
      ;;--------------------------------------------------------------
      (if (or (not (number? height)) (<= height 0))
          face-id
          (let ((attrs (realized-face-attributes display face-id)))
            (if (not attrs)
                face-id
                (let* ((attrs (attributes-remove attrs ':font))
                       (attrs (attributes-set attrs ':height height)))
                  (lookup-face display attrs))))))

    (define (smaller-face display face-id steps)
      ;; GNU Emacs's `smaller_face` (`xfaces.c:5296`): "Return a face
      ;; ... like the face with id FACE_ID on frame F, but has a font
      ;; that is STEPS steps smaller. STEPS < 0 means larger."
      ;;
      ;; The C walks in half-point steps and counts a step each time the
      ;; realized font's height actually changes on that side; the
      ;; display's `face-metrics` is what FONT_HEIGHT answers here.
      ;;--------------------------------------------------------------
      (let* ((attrs (or (realized-face-attributes display face-id)
                        (face-attributes-empty)))
             (delta (if (< steps 0) 5 -5))
             (steps (abs steps))
             (pt (face-absolute-height display face-id))
             (last-pt pt)
             (last-height (let ((m (face-metrics display attrs)))
                            (+ (car m) (cdr m))))
             (new-face-id face-id))
        (let loop ((steps steps) (pt pt) (last-pt last-pt)
                   (last-height last-height) (new-face-id new-face-id))
          (if (and (> steps 0)
                   (> (+ pt delta) 0)
                   (< (abs (- last-pt pt)) 100))
              (let* ((pt2 (+ pt delta))
                     (attrs2 (attributes-set attrs ':height pt2))
                     (fid2 (lookup-face display attrs2))
                     (r2 (or (realized-face-attributes display fid2)
                             attrs2))
                     (m (face-metrics display r2))
                     (h (+ (car m) (cdr m))))
                (if (if (< delta 0)
                        (< h last-height)
                        (> h last-height))
                    (loop (- steps 1) pt2 pt2 h fid2)
                    (loop steps pt2 last-pt last-height fid2)))
              new-face-id))))

    (define (face-remapping-alist)
      ;; GNU Emacs's `Vface_remapping_alist' (`xfaces.c:2141'), which is
      ;; buffer-local wherever a remapping mode has set it: an alist of
      ;; `(FACE SPEC ...)', where the specs are what FACE is *drawn* as in
      ;; this buffer.
      ;;
      ;; Read through the buffer's own slots, which is where a
      ;; buffer-local variable lives here, and with `()' when there is no
      ;; current buffer - Emacs's global value.
      ;;--------------------------------------------------------------
      (let ((buffer (current-buffer)))
        (if buffer
            (buffer-local-value buffer 'face-remapping-alist '())
            '())))

    (define (merge-face-ref face-ref to . args)
      ;; GNU Emacs's `merge_face_ref': merge a *reference* to a face or
      ;; faces - what the `face' text property holds - into TO.
      ;;
      ;; A reference may be a face name, a property list of attributes,
      ;; or a list of either.
      ;;
      ;; **A list is merged from the END backwards**, which is Emacs's
      ;; own rule and the opposite of reading order: "This is a list of
      ;; face refs.  Those at the beginning of the list take precedence
      ;; over what follows, so we have to merge from the end backwards"
      ;; (`xfaces.c:2989'). So a list whose first element is
      ;; `(:weight italic)' and whose last is `bold' comes out *italic* -
      ;; the first element wins - and a remapping's relative `:height`,
      ;; which `face-remap-add-relative' puts first, survives the base
      ;; face that follows it. Merging forwards instead is what made
      ;; `text-scale-mode' do nothing: the base face's absolute height
      ;; overwrote the scale.
      ;;
      ;; **A face name goes through the buffer's remapping first**, and a
      ;; remapped face is answered *entirely* by its remapping - that is
      ;; Emacs's `get_lface_attributes' (`xfaces.c:2124'), which resets
      ;; the attribute vector before merging the mapping, so a
      ;; buffer-local adjustment overrides the global face rather than
      ;; adding to it.
      ;;
      ;; **ARGS carries the faces being remapped right now**, which is
      ;; Emacs's `named_merge_points' (`push_named_merge_point',
      ;; `xfaces.c:2100'). A remapping's base spec is usually the face
      ;; itself - `face-remap-add-relative' writes `(FACE SPEC ... FACE)'
      ;; - so without the guard reading a remapped face recurses for
      ;; ever. Emacs's answer when the face is already on the chain is
      ;; `get_lface_attributes_no_remap': its global definition.
      ;;
      ;; This is the second argument the tree's rule sanctions: Emacs
      ;; threads `named_merge_points' through the call, and a dynamic
      ;; binding here would be exactly what the rule forbids.
      ;;--------------------------------------------------------------
      (let ((pending (if (pair? args) (car args) '())))
        (cond
         ((not face-ref) to)
         ((symbol? face-ref)
          (let ((remapping (and (not (memq face-ref pending))
                                (assq face-ref (face-remapping-alist)))))
            (if remapping
                (merge-face-ref (cdr remapping) (face-attributes-empty)
                                (cons face-ref pending))
                (merge-face-vectors (face-realized-attributes face-ref) to))))
         ((and (pair? face-ref)
               (memq (car face-ref) '(foreground-color background-color)))
          ;; `(FOREGROUND-COLOR . COLOR)' or `(BACKGROUND-COLOR .
          ;; COLOR)', Emacs's `merge_face_ref' first arm
          ;; (`xfaces.c:2727'). `wid-edit.scm`'s colour widget builds
          ;; exactly this - `(list (cons 'foreground-color value))' -
          ;; as a sample spec, and without the arm the list was taken
          ;; for a list of face references and `reverse' got the dotted
          ;; pair, which is the crash that opening Customize Face hit.
          ;;
          ;; A colour that is not a string is *ignored*: the C marks the
          ;; reference invalid and, on the display path (ERR_MSGS nil),
          ;; simply merges nothing; only the Lisp entry points log it.
          (if (string? (cdr face-ref))
              (merge-face-vectors
               (list (if (eq? (car face-ref) 'foreground-color)
                         ':foreground ':background)
                     (cdr face-ref))
               to)
              to))
         ((pair? face-ref)
          (if (keyword? (car face-ref))
              ;; The property-list form: the attributes themselves.
              (merge-face-vectors face-ref to)
              ;; Or a list of references, merged backwards so that the
              ;; first one is merged last and therefore wins.
              (let loop ((rest (reverse face-ref)) (to to))
                (if (null? rest)
                    to
                    (loop (cdr rest)
                          (merge-face-ref (car rest) to pending))))))
         (else to))))

    (define (keyword? x)
      ;; A face attribute name: a symbol whose name starts with a colon.
      ;;--------------------------------------------------------------
      (and (symbol? x)
           (let ((name (symbol->string x)))
             (and (> (string-length name) 0)
                  (char=? (string-ref name 0) #\:)))))

    ;;----------------------------------------------------------------
    ;; Folding a face down onto what a terminal can show

    ;; `realize_tty_face' folds a weight and a slant to a switch, and the
    ;; numbers it compares come from `font.c`'s tables - which live in
    ;; `(schemacs faces)`, beside `face-valid-attribute-values`, because
    ;; `(schemacs font)` is above both libraries. These two names are
    ;; kept (and exported) as the tables a terminal's fold-down uses.
    (define *tty-weight-table* font-weight-table)
    (define *tty-slant-table* font-slant-table)

    (define (font-style-to-number table style default)
      ;; GNU Emacs's `font_style_to_value' (`font.c:953'), the half this
      ;; tree needs: the numeric value of the element of TABLE whose name
      ;; list holds STYLE, matched exactly first and then
      ;; case-insensitively - `FONT_WEIGHT_NAME_NUMERIC' and
      ;; `FONT_SLANT_NAME_NUMERIC' (`font.h:224`) read that answer as
      ;; well as its index. A STYLE naming nothing answers DEFAULT, which
      ;; is the C's "not found" (-1) for the two comparisons made here.
      ;;--------------------------------------------------------------
      (if (not (symbol? style))
          default
          (let ((name (symbol->string style))
                (n (vector-length table)))
            (let loop ((i 0))
              (if (= i n)
                  ;; The case-folding pass.
                  (let again ((i 0))
                    (if (= i n)
                        default
                        (let* ((elt (vector-ref table i))
                               (len (vector-length elt)))
                          (let scan ((j 1))
                            (if (= j len)
                                (again (+ i 1))
                                (if (string-ci=? name
                                                 (symbol->string
                                                  (vector-ref elt j)))
                                    (vector-ref elt 0)
                                    (scan (+ j 1))))))))
                  (let* ((elt (vector-ref table i))
                         (len (vector-length elt)))
                    (let scan ((j 1))
                      (if (= j len)
                          (loop (+ i 1))
                          (if (eq? style (vector-ref elt j))
                              (vector-ref elt 0)
                              (scan (+ j 1)))))))))))

    (define (tty-weight-number weight)
      ;; The numeric weight of a weight name - `FONT_WEIGHT_NAME_NUMERIC'
      ;; (`font.h:224') - with 100 - `normal' - for one that names
      ;; nothing, as before.
      ;;--------------------------------------------------------------
      (font-style-to-number font-weight-table weight 100))

    (define (tty-slant-number slant)
      ;; The numeric slant of a slant name - `FONT_SLANT_NAME_NUMERIC' -
      ;; with 100 for one that names nothing.
      ;;--------------------------------------------------------------
      (font-style-to-number font-slant-table slant 100))

    (define (map-tty-color name)
      ;; GNU Emacs's `map_tty_color': the index of the terminal colour to
      ;; draw NAME with. Emacs answers with the terminal's own colour when
      ;; it has one by that name and the *nearest* one when it has not -
      ;; and it usually has not, because almost nothing a face spec names
      ;; (`grey75', `magenta4', `lightskyblue1') is an ANSI colour. That
      ;; approximation is `tty-colors'' business: `tty_lookup_color' calls
      ;; `tty-color-desc' and takes the INDEX out of the `(NAME INDEX R G
      ;; B)' it answers, which is `tty-color-translate'.
      ;;--------------------------------------------------------------
      (tty-color-translate name))

    (define (tty-capable-p options)
      ;; GNU Emacs's `tty_capable_p': whether the terminal can show the
      ;; attributes in OPTIONS, a plist. This is the question
      ;; `display-supports-face-attributes-p' asks of the display, and on
      ;; a terminal the answer is the same one - a termcap frame can show
      ;; weight, slant, underline and inverse-video and nothing else.
      ;;--------------------------------------------------------------
      (let loop ((rest options))
        (cond
         ((not (and (pair? rest) (pair? (cdr rest)))) #t)
         ((memq (car rest) '(:weight :slant :underline :inverse-video
                                      :foreground :background :strike-through
                                      :overline))
          (loop (cddr rest)))
         (else #f))))

    (define (realize-tty-face attrs)
      ;; GNU Emacs's `realize_tty_face': fold a set of face attributes
      ;; down onto what a terminal can actually draw, and answer that.
      ;;
      ;; Everything a graphical display would do with a face is dropped
      ;; here: `:family', `:foundry', `:width', `:box', `:stipple' and
      ;; `:height' have no terminal equivalent, so two faces that differ
      ;; only in their font are the *same* face on a terminal. What
      ;; survives is a handful of switches and a pair of colours, which is
      ;; what `term.c' turns into escape sequences.
      ;;--------------------------------------------------------------
      (let ((weight (tty-weight-number (attribute-value attrs ':weight)))
            (slant (tty-slant-number (attribute-value attrs ':slant)))
            (underline (attribute-value attrs ':underline))
            (reverse (attribute-value attrs ':inverse-video))
            (strike (attribute-value attrs ':strike-through))
            (overline (attribute-value attrs ':overline))
            (foreground (attribute-value attrs ':foreground))
            (background (attribute-value attrs ':background)))
        (list ':bold (> weight 100)
              ':italic (not (= slant 100))
              ':reverse (and (not (eq? reverse *undefined-face-attribute*))
                             (and reverse #t))
              ':strike-through (and (not (eq? strike *undefined-face-attribute*))
                                    (and strike #t))
              ':overline (and (not (eq? overline *undefined-face-attribute*))
                              (and overline #t))
              ;; `:underline' is t for a plain underline, a colour name
              ;; for a coloured one, or a plist; all three mean "draw an
              ;; underline" to a terminal.
              ':underline (cond
                           ((eq? underline *undefined-face-attribute*) #f)
                           ((not underline) #f)
                           (else #t))
              ':foreground (if (and (string? foreground)
                                    (not (eq? foreground *undefined-face-attribute*)))
                               (map-tty-color foreground)
                               *undefined-face-attribute*)
              ':background (if (and (string? background)
                                    (not (eq? background *undefined-face-attribute*)))
                               (map-tty-color background)
                               *undefined-face-attribute*))))


    ;;----------------------------------------------------------------
    ;; The colours a frame knows

    (define (defined-colors . args)
      ;; GNU Emacs's `defined-colors' (`faces.el:1846'): "Return a list
      ;; of colors supported for a particular frame. The argument FRAME
      ;; specifies which frame to try. The value may be different for
      ;; frames on different display types. If FRAME doesn't support
      ;; colors, the value is nil. If FRAME is nil, that stands for the
      ;; selected frame."
      ;;
      ;; The window-system half is `xw-defined-colors', which asks the X
      ;; server for the colour names it knows; there is no X client in
      ;; this tree, so the answer is `tty-colors.el`'s
      ;; `color-name-rgb-alist` - the X11 names Emacs itself keeps for a
      ;; terminal's nearest-colour fallback. A named substitution for the
      ;; server's own list, not a second colour model.
      ;;--------------------------------------------------------------
      (let ((frame (if (and (pair? args) (car args))
                       (car args)
                       (selected-frame))))
        (if (display-graphic-p frame)
            (map car *color-name-rgb-alist*)
            (map car (tty-color-alist frame)))))


    (define (color-values color . args)
      ;; GNU Emacs's `color-values' (`faces.el:1941'): "Return a
      ;; description of the color named COLOR on frame FRAME", as a list
      ;; of three integers 0..65535, or nil when FRAME cannot display it.
      ;;
      ;; Emacs's home for this is `faces.el' and its graphic arm asks the
      ;; X server (`xw-color-values').  This tree has no X client, so the
      ;; graphic arm answers from `tty-colors'' X11 name table - the same
      ;; substitution `defined-colors' above makes - after canonicalising
      ;; the name the way X name matching does (case-insensitive, blanks
      ;; ignored).  On a terminal it is `tty-color-values', which already
      ;; canonicalises and falls back to the terminal's approximation.
      ;;--------------------------------------------------------------
      (let ((frame (if (and (pair? args) (car args))
                       (car args)
                       (selected-frame))))
        (cond
         ((member color '(unspecified "unspecified-fg" "unspecified-bg"))
          #f)
         ((display-graphic-p frame)
          (and (string? color)
               (or (tty-color-standard-values color)
                   (tty-color-standard-values
                    (tty-color-canonicalize color)))))
         (else
          (tty-color-values color frame)))))


    ;;----------------------------------------------------------------
    ;; Installing the seams `(schemacs faces)` declared

    (*defined-colors-function* defined-colors)
    (*font-family-list-function* font-family-list)
    (*x-bitmap-file-path-files-function*
     (lambda ()
       ;; Emacs's `(apply #'nconc (mapcar (lambda (dir) (and
       ;; (file-readable-p dir) (file-directory-p dir) (directory-files
       ;; dir 'full))) x-bitmap-file-path)'.
       (apply nconc
              (map (lambda (dir)
                     (and (file-readable-p dir)
                          (file-directory-p dir)
                          (directory-files dir #t)))
                   (x-bitmap-file-path)))))

    ))
