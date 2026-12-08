(define-library (schemacs cus-face)
  ;; This library mirrors GNU Emacs's `lisp/cus-face.el' - "customization
  ;; support for faces": the attribute table Customize edits a face
  ;; through, and the readers built on it.
  ;;
  ;; **Three of the file's definitions live where their machinery does,
  ;; and are not repeated here** (the same placements `(schemacs faces)'
  ;; and `(schemacs theme)' record):
  ;;
  ;;   * `custom-declare-face` is in `(schemacs faces)`, beside
  ;;     `defface` and `face-spec-set`, because the face machinery needs
  ;;     it;
  ;;   * `custom-theme-set-faces` and `custom-set-faces` are in
  ;;     `(schemacs theme)`, beside `custom-push-theme`, which is what
  ;;     they record through;
  ;;   * `custom-theme-reset-faces`, likewise theme.scm's.
  ;;
  ;; What is here is the attribute alist and what reads it:
  ;; `custom-face-attributes`, `custom-face-attributes-get`,
  ;; `custom-reset-faces`, and `custom-facep`'s obsolete alias.
  ;;
  ;; **The attribute table is data whose widget types are symbols**, as
  ;; in Emacs: `string`, `choice`, `color`, `cons`, ... are looked up
  ;; by `widget-convert` when a Customize buffer is built, not
  ;; evaluated here. Each entry may carry two filter procedures, added
  ;; with the quasiquote commas Emacs's backquote uses. A widget type
  ;; that this tree has no widget for yet - `face` is the only one the
  ;; table names (in `:inherit`) - is a gap for the cus-edit tranche to
  ;; close.

  (import (scheme base)
          (only (schemacs faces) face-attribute facep)
          (only (schemacs theme) custom-theme-reset-faces)
          (only (schemacs fns) plist-get)
          (only (schemacs core byte-run) define-obsolete-function-alias))

  (export custom-face-attributes custom-face-attributes-get
          custom-reset-faces)

  (begin

    (define custom-face-attributes
      ;; GNU Emacs's `custom-face-attributes': "Alist of face
      ;; attributes. The elements are of the form (KEY TYPE
      ;; PRE-FILTER POST-FILTER), where KEY is the name of the
      ;; attribute, TYPE is a widget type for editing the attribute,
      ;; PRE-FILTER is a function to make the attribute's value suitable
      ;; for the customization widget, and POST-FILTER is a function to
      ;; make the customized value suitable for storing."
      ;;--------------------------------------------------------------
      `((:family
         (string :tag "Font Family"
                 :completions custom-face--font-completion
                 :help-echo "Font family or fontset alias name (with completion)."))

        (:foundry
         (string :tag "Font Foundry"
                 :help-echo "Font foundry name."))

        ;; The width, weight, and slant should be in sync with font.c.
        (:width
         (choice :tag "Width"
                 :help-echo "Font width."
                 :value normal
                 (const :tag "compressed" condensed)
                 (const :tag "condensed" condensed)
                 (const :tag "demiexpanded" semi-expanded)
                 (const :tag "expanded" expanded)
                 (const :tag "extracondensed" extra-condensed)
                 (const :tag "extra-condensed" extra-condensed)
                 (const :tag "extraexpanded" extra-expanded)
                 (const :tag "extra-expanded" extra-expanded)
                 (const :tag "narrow" condensed)
                 (const :tag "normal" normal)
                 (const :tag "medium" normal)
                 (const :tag "regular" normal)
                 (const :tag "semicondensed" semi-condensed)
                 (const :tag "demicondensed" semi-condensed)
                 (const :tag "semi-condensed" semi-condensed)
                 (const :tag "semiexpanded" semi-expanded)
                 (const :tag "ultracondensed" ultra-condensed)
                 (const :tag "ultra-condensed" ultra-condensed)
                 (const :tag "ultraexpanded" ultra-expanded)
                 (const :tag "ultra-expanded" ultra-expanded)
                 (const :tag "wide" extra-expanded)))

        (:height
         (choice :tag "Height"
                 :help-echo "Face's font size."
                 :value 1.0
                 (integer :tag "Font size in 1/10 pt")
                 (number :tag "Scale" 1.0)))

        (:weight
         (choice :tag "Weight"
                 :help-echo "Font weight."
                 :value normal
                 (const :tag "thin" thin)
                 (const :tag "ultralight" ultra-light)
                 (const :tag "ultra-light" ultra-light)
                 (const :tag "extralight" ultra-light)
                 (const :tag "extra-light" ultra-light)
                 (const :tag "light" light)
                 (const :tag "semilight" semi-light)
                 (const :tag "semi-light" semi-light)
                 (const :tag "demilight" semi-light)
                 (const :tag "normal" normal)
                 (const :tag "regular" regular)
                 (const :tag "book" normal)
                 (const :tag "medium" medium)
                 (const :tag "semibold" semi-bold)
                 (const :tag "semi-bold" semi-bold)
                 (const :tag "demibold" semi-bold)
                 (const :tag "demi-bold" semi-bold)
                 (const :tag "bold" bold)
                 (const :tag "extrabold" extra-bold)
                 (const :tag "extra-bold" extra-bold)
                 (const :tag "ultrabold" extra-bold)
                 (const :tag "ultra-bold" extra-bold)
                 (const :tag "heavy" heavy)
                 (const :tag "black" heavy)
                 (const :tag "ultra-heavy" ultra-heavy)
                 (const :tag "ultraheavy" ultra-heavy)))

        (:slant
         (choice :tag "Slant"
                 :help-echo "Font slant."
                 :value normal
                 (const :tag "italic" italic)
                 (const :tag "oblique" oblique)
                 (const :tag "normal" normal)
                 (const :tag "roman" roman)))

        (:underline
         (choice :tag "Underline"
                 :help-echo "Control text underlining."
                 (const :tag "Off" #f)
                 (list :tag "On"
                       :value (:color foreground-color :style line :position #f)
                       (const :format "" :value :color)
                       (choice :tag "Color"
                               (const :tag "Foreground Color" foreground-color)
                               color)
                       (const :format "" :value :style)
                       (choice :tag "Style"
                               (const :tag "Line" line)
                               (const :tag "Double line" double-line)
                               (const :tag "Wave" wave)
                               (const :tag "Dots" dots)
                               (const :tag "Dashes" dashes))
                       (const :format "" :value :position)
                       (choice :tag "Position"
                               (const :tag "At Default Position" #f)
                               (const :tag "At Bottom Of Text" #t)
                               (integer :tag "Pixels Above Bottom Of Text"))))
         ;; filter to make value suitable for customize
         ,(lambda (real-value)
            (and real-value
                 (let ((color
                        (or (and (pair? real-value) (plist-get real-value ':color))
                            (and (string? real-value) real-value)
                            'foreground-color))
                       (style
                        (or (and (pair? real-value) (plist-get real-value ':style))
                            'line))
                       (position (and (pair? real-value)
                                      (plist-get real-value ':position))))
                   (list ':color color ':style style ':position position))))
         ;; filter to make customized-value suitable for storing
         ,(lambda (cus-value)
            (and cus-value
                 (let ((color (plist-get cus-value ':color))
                       (style (plist-get cus-value ':style))
                       (position (plist-get cus-value ':position)))
                   (cond ((and (eq? style 'line) (not position))
                          ;; Use simple value for default style
                          (if (eq? color 'foreground-color) #t color))
                         (else
                          (list ':color color ':style style
                                ':position position)))))))

        (:overline
         (choice :tag "Overline"
                 :help-echo "Control text overlining."
                 (const :tag "Off" #f)
                 (const :tag "On" #t)
                 (color :tag "Colored")))

        (:strike-through
         (choice :tag "Strike-through"
                 :help-echo "Control text strike-through."
                 (const :tag "Off" #f)
                 (const :tag "On" #t)
                 (color :tag "Colored")))

        (:box
         ;; Fixme: this can probably be done better.
         (choice :tag "Box around text"
                 :help-echo "Control box around text."
                 (const :tag "Off" #f)
                 (list :tag "Box"
                       :value (:line-width (2 . 2) :color "grey75" :style released-button)
                       (const :format "" :value :line-width)
                       (cons :tag "Width" :extra-offset 2
                             (integer :tag "Vertical")
                             (integer :tag "Horizontal"))
                       (const :format "" :value :color)
                       (choice :tag "Color" (const :tag "*" #f) color)
                       (const :format "" :value :style)
                       (choice :tag "Style"
                               (const :tag "Raised" released-button)
                               (const :tag "Sunken" pressed-button)
                               (const :tag "Flat" flat-button)
                               (const :tag "None" #f))))
         ;; filter to make value suitable for customize
         ,(lambda (real-value)
            (and real-value
                 (let ((lwidth
                        (or (and (pair? real-value)
                                 (if (or (pair? (cdr real-value))
                                         (null? (cdr real-value)))
                                     (plist-get real-value ':line-width)
                                     real-value))
                            (and (integer? real-value) real-value)
                            '(1 . 1)))
                       (color
                        (or (and (pair? real-value) (plist-get real-value ':color))
                            (and (string? real-value) real-value)
                            #f))
                       (style
                        (and (pair? real-value) (plist-get real-value ':style))))
                   (if (integer? lwidth)
                       (set! lwidth (cons (abs lwidth) lwidth)))
                   (list ':line-width lwidth ':color color ':style style))))
         ;; filter to make customized-value suitable for storing
         ,(lambda (cus-value)
            (and cus-value
                 (let ((lwidth (plist-get cus-value ':line-width))
                       (color (plist-get cus-value ':color))
                       (style (plist-get cus-value ':style)))
                   (cond ((and (not color) (not style))
                          lwidth)
                         ((and (not lwidth) (not style))
                          ;; actually can't happen, because LWIDTH is
                          ;; always an int
                          color)
                         (else
                          ;; Keep as a plist, but remove null entries
                          (append (if lwidth (list ':line-width lwidth) '())
                                  (if color (list ':color color) '())
                                  (if style (list ':style style) '()))))))))

        (:inverse-video
         (choice :tag "Inverse-video"
                 :help-echo "Control whether text should be in inverse-video."
                 (const :tag "Off" #f)
                 (const :tag "On" #t)))

        (:foreground
         (color :tag "Foreground"
                :help-echo "Set foreground color (name or #RRGGBB hex spec)."))

        (:distant-foreground
         (color :tag "Distant Foreground"
                :help-echo "Set distant foreground color (name or #RRGGBB hex spec)."))

        (:background
         (color :tag "Background"
                :help-echo "Set background color (name or #RRGGBB hex spec)."))

        (:stipple
         (choice :tag "Stipple"
                 :help-echo "Background bit-mask"
                 (const :tag "None" #f)
                 (file :tag "File"
                       :help-echo "Name of bitmap file."
                       :must-match #t)))
        (:extend
         (choice :tag "Extend"
                 :help-echo "Control whether attributes should be extended after EOL."
                 (const :tag "Off" #f)
                 (const :tag "On" #t)))
        (:inherit
         (repeat :tag "Inherit"
                 :help-echo "List of faces to inherit attributes from."
                 (face :Tag "Face" default))
         ;; filter to make value suitable for customize
         ,(lambda (real-value)
            (cond ((or (not real-value) (null? real-value)
                       (eq? real-value 'unspecified))
                   #f)
                  ((symbol? real-value)
                   (list real-value))
                  (else
                   real-value)))
         ;; filter to make customized-value suitable for storing
         ,(lambda (cus-value)
            (if (and (pair? cus-value) (null? (cdr cus-value)))
                (car cus-value)
                cus-value)))))

    (define (custom-face-attributes-get face frame)
      ;; GNU Emacs's `custom-face-attributes-get': "For FACE on FRAME,
      ;; return an alternating list describing its attributes. ... If
      ;; FRAME is nil, use the global defaults for FACE."
      ;;--------------------------------------------------------------
      (let ((attrs custom-face-attributes)
            (plist '()))
        (let loop ((rest attrs))
          (when (pair? rest)
            (let* ((attribute (car (car rest)))
                   (value (face-attribute face attribute frame)))
              (unless (or (eq? value 'unspecified)
                          (and (or (not value) (null? value))
                               (memq attribute '(:inherit))))
                (set! plist (cons attribute (cons value plist)))))
            (loop (cdr rest))))
        plist))

    (define (custom-reset-faces . args)
      ;; GNU Emacs's `custom-reset-faces': "Reset the specs of some faces
      ;; to their specs in specified themes. This creates settings in the
      ;; `user' theme."
      ;;--------------------------------------------------------------
      (apply custom-theme-reset-faces 'user args))

    (define-obsolete-function-alias custom-facep facep "28.1")

    ))
