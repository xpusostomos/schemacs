(define-library (schemacs fringe)
  ;; This library mirrors GNU Emacs's `src/fringe.c' and `lisp/fringe.el'.
  ;; Both map to `schemacs/fringe.scm' in this tree's layout, so the C
  ;; half comes first - the bitmap registry, the logical-indicator
  ;; mappings and the four public bitmap functions - and the Lisp half
  ;; follows: the fringe styles, the mode commands and the bitmap
  ;; helpers.
  ;;
  ;; **Why this file exists.** The redisplay used four hard-coded bitmap
  ;; vectors. `fringe.c' has a registry of 24 standard bitmaps, a
  ;; user-defined table, per-bitmap faces, and two alists -
  ;; `fringe-indicator-alist' and `fringe-cursor-alist' - mapping a
  ;; logical indicator to the physical bitmap. That registry and those
  ;; lookups are here now; `xdisp.scm' still owns drawing, because face
  ;; realization sits above this library.
  ;;
  ;; The per-row fields `fringe.c' keeps - which bitmap each fringe
  ;; shows, the face and offset, the overlay arrow and the
  ;; boundary/empty-line indicators - are on `<glyph-row>' in
  ;; `(schemacs glyph)' already. The `update_window_fringes' pass that
  ;; fills them is the next tranche; the current redisplay selects the
  ;; truncation and continuation bitmaps through the logical mapping
  ;; below.
  ;;
  ;; **Named, not carried**: display margins and therefore
  ;; `fringes-outside-margins' placement; drawing `fringe-cursor-alist'
  ;; bitmaps over a GUI cursor; `overflow-newline-into-fringe'; and the
  ;; buffer-boundary / empty-line indicator pass. Their variables and
  ;; data are present so the public API answers, but the redisplay does
  ;; not set those row flags yet.
  ;;--------------------------------------------------------------
  (import
    (scheme base)
    (only (guile) ceiling delq make-hash-table hash-ref hash-remove! hash-set!
          string-downcase exact->inexact)
    (only (schemacs custom)
          define-custom defgroup custom-initialize-reset)
    (only (schemacs symbol-props) get put)
    (only (schemacs glyph)
          glyph-row-left-fringe-bitmap glyph-row-right-fringe-bitmap
          glyph-row-overlay-arrow-bitmap
          glyph-row-start glyph-row-end display-pos-pos
          glyph-row-for-charpos-p)
    (only (schemacs matrix)
          window-current-matrix glyph-matrix-height glyph-matrix-row-ref)
    (only (schemacs buffer)
          current-buffer buffer-beg buffer-z
          buffer-local-value set-buffer-local-value! local-variable-p)
    (only (schemacs frame)
          selected-frame frame-char-width frame-parameters
          modify-frame-parameters modify-all-frames-parameters
          *default-frame-alist* window-fringes window-point
          window-buffer selected-window window-live-p)
    (only (schemacs window) force-window-update
          *overflow-newline-into-fringe-function*)
    (only (schemacs command) define-command))

  (export
   ;; `fringe.c''s registry and bitmap record
   *fringe-bitmaps* *fringe-faces* *max-used-fringe-bitmap*
   standard-fringe-bitmap-count
   <fringe-bitmap> fringe-bitmap?
   fringe-bitmap-bits fringe-bitmap-height fringe-bitmap-width
   fringe-bitmap-period fringe-bitmap-align fringe-bitmap-dynamic?
   lookup-fringe-bitmap get-fringe-bitmap-name get-fringe-bitmap-data
   fringe-bitmap-face set-fringe-bitmap-face
   fringe-align-center fringe-align-top fringe-align-bottom
   ;; the four public functions
   define-fringe-bitmap destroy-fringe-bitmap
   set-fringe-bitmap-face fringe-bitmaps-at-pos
   ;; buffer-local state (`buffer.c' DEFVAR_PER_BUFFER)
   *fringe-indicator-alist* fringe-indicator-alist
   set!fringe-indicator-alist
   *fringe-cursor-alist* fringe-cursor-alist set!fringe-cursor-alist
   *indicate-empty-lines* indicate-empty-lines set!indicate-empty-lines
   *indicate-buffer-boundaries* indicate-buffer-boundaries
   set!indicate-buffer-boundaries
   *overflow-newline-into-fringe* overflow-newline-into-fringe
   ;; logical -> physical
   get-logical-fringe-bitmap get-logical-cursor-bitmap
   ;; `fringe.el'
   fringe-bitmap-p fringe-styles fringe-mode-explicit
   set-fringe-mode-1 set-fringe-mode fringe--check-style
   fringe-mode-initialize *fringe-mode* fringe-mode-value
   set-fringe-mode-value! fringe-query-style fringe-mode
   set-fringe-style fringe-columns fringe-custom-set-bitmap
   *fringe-completing-read-function* set-fringe-completing-read-function!)

  (begin

    ;;----------------------------------------------------------------
    ;; `struct fringe_bitmap' (`fringe.c:69')
    ;;----------------------------------------------------------------
    ;;
    ;; BITS is a vector of rows, each an unsigned short with the high
    ;; bit leftmost. HEIGHT is the row count, WIDTH 1..16, PERIOD the
    ;; period of a repeating bitmap (0 for none), and ALIGN `center',
    ;; `top' or `bottom'. DYNAMIC is true for a user-defined bitmap.
    (define fringe-align-center 'center)
    (define fringe-align-top 'top)
    (define fringe-align-bottom 'bottom)

    (define-record-type <fringe-bitmap>
      (%make-fringe-bitmap bits height width period align dynamic)
      fringe-bitmap?
      (bits    fringe-bitmap-bits)
      (height  fringe-bitmap-height)
      (width   fringe-bitmap-width)
      (period  fringe-bitmap-period)
      (align   fringe-bitmap-align)
      (dynamic fringe-bitmap-dynamic?))

    ;;----------------------------------------------------------------
    ;; The standard bitmaps (`fringe.c:86'-`:480')
    ;;----------------------------------------------------------------
    ;;
    ;; The order matches `fringe.el''s symbol list and the C's
    ;; `standard_bitmaps'. Index 0 is NO_FRINGE_BITMAP; 1 is
    ;; `question-mark', the C's undefined/fallback bitmap.
    (define standard-fringe-bitmap-count 25)

    (define (standard-bitmap bits height width period align)
      (%make-fringe-bitmap bits height width period align #f))

    (define question-mark-bits
      (vector #x3c #x7e #xc3 #xc3 #x0c #x18 #x18 #x00 #x18 #x18))
    (define exclamation-mark-bits
      (vector #x18 #x18 #x18 #x18 #x18 #x18 #x18 #x00 #x18 #x18))
    (define left-arrow-bits
      (vector #x18 #x30 #x60 #xfc #xfc #x60 #x30 #x18))
    (define right-arrow-bits
      (vector #x18 #x0c #x06 #x3f #x3f #x06 #x0c #x18))
    (define up-arrow-bits
      (vector #x18 #x3c #x7e #xff #x18 #x18 #x18 #x18))
    (define down-arrow-bits
      (vector #x18 #x18 #x18 #x18 #xff #x7e #x3c #x18))
    (define left-curly-arrow-bits
      (vector #x3c #x7c #xc0 #xe4 #xfc #x7c #x3c #x7c))
    (define right-curly-arrow-bits
      (vector #x3c #x3e #x03 #x27 #x3f #x3e #x3c #x3e))
    (define large-circle-bits
      (vector #x3c #x7e #xff #xff #xff #xff #x7e #x3c))
    (define left-triangle-bits
      (vector #x03 #x0f #x1f #x3f #x3f #x1f #x0f #x03))
    (define right-triangle-bits
      (vector #xc0 #xf0 #xf8 #xfc #xfc #xf8 #xf0 #xc0))
    (define top-left-angle-bits
      (vector #xfc #xfc #xc0 #xc0 #xc0 #xc0 #xc0 #x00))
    (define top-right-angle-bits
      (vector #x3f #x3f #x03 #x03 #x03 #x03 #x03 #x00))
    (define bottom-left-angle-bits
      (vector #x00 #xc0 #xc0 #xc0 #xc0 #xc0 #xfc #xfc))
    (define bottom-right-angle-bits
      (vector #x00 #x03 #x03 #x03 #x03 #x03 #x3f #x3f))
    (define left-bracket-bits
      (vector #xfc #xfc #xc0 #xc0 #xc0 #xc0 #xc0 #xc0 #xfc #xfc))
    (define right-bracket-bits
      (vector #x3f #x3f #x03 #x03 #x03 #x03 #x03 #x03 #x3f #x3f))
    (define filled-rectangle-bits
      (vector #xfe #xfe #xfe #xfe #xfe #xfe #xfe #xfe
              #xfe #xfe #xfe #xfe #xfe))
    (define hollow-rectangle-bits
      (vector #xfe #x82 #x82 #x82 #x82 #x82 #x82 #x82
              #x82 #x82 #x82 #x82 #xfe))
    (define filled-square-bits
      (vector #x7e #x7e #x7e #x7e #x7e #x7e))
    (define hollow-square-bits
      (vector #x7e #x42 #x42 #x42 #x42 #x7e))
    (define vertical-bar-bits
      (vector #xc0 #xc0 #xc0 #xc0 #xc0 #xc0 #xc0
              #xc0 #xc0 #xc0 #xc0 #xc0 #xc0))
    (define horizontal-bar-bits
      (vector #xfe #xfe))
    (define empty-line-bits
      (vector #x00 #x3c #x00 #x00 #x3c #x00 #x00 #x3c #x00
              #x00 #x3c #x00 #x00 #x3c #x00 #x00 #x3c #x00
              #x00 #x3c #x00 #x00 #x3c #x00 #x00 #x3c #x00
              #x00 #x3c #x00 #x00 #x3c #x00 #x00 #x3c #x00
              #x00 #x3c #x00 #x00 #x3c #x00 #x00 #x3c #x00
              #x00 #x3c #x00 #x00 #x3c #x00 #x00 #x3c #x00
              #x00 #x3c #x00 #x00 #x3c #x00 #x00 #x3c #x00
              #x00 #x3c #x00 #x00 #x3c #x00 #x00 #x3c #x00))

    (define standard-fringe-bitmaps
      (vector
       #f
       (standard-bitmap question-mark-bits 10 8 0 fringe-align-center)
       (standard-bitmap exclamation-mark-bits 10 8 0 fringe-align-center)
       (standard-bitmap left-arrow-bits 8 8 0 fringe-align-center)
       (standard-bitmap right-arrow-bits 8 8 0 fringe-align-center)
       (standard-bitmap up-arrow-bits 8 8 0 fringe-align-top)
       (standard-bitmap down-arrow-bits 8 8 0 fringe-align-bottom)
       (standard-bitmap left-curly-arrow-bits 8 8 0 fringe-align-center)
       (standard-bitmap right-curly-arrow-bits 8 8 0 fringe-align-center)
       (standard-bitmap large-circle-bits 8 8 0 fringe-align-center)
       (standard-bitmap left-triangle-bits 8 8 0 fringe-align-center)
       (standard-bitmap right-triangle-bits 8 8 0 fringe-align-center)
       (standard-bitmap top-left-angle-bits 8 8 0 fringe-align-top)
       (standard-bitmap top-right-angle-bits 8 8 0 fringe-align-top)
       (standard-bitmap bottom-left-angle-bits 8 8 0 fringe-align-bottom)
       (standard-bitmap bottom-right-angle-bits 8 8 0 fringe-align-bottom)
       (standard-bitmap left-bracket-bits 10 8 0 fringe-align-center)
       (standard-bitmap right-bracket-bits 10 8 0 fringe-align-center)
       (standard-bitmap filled-rectangle-bits 13 8 0 fringe-align-center)
       (standard-bitmap hollow-rectangle-bits 13 8 0 fringe-align-center)
       (standard-bitmap filled-square-bits 6 8 0 fringe-align-center)
       (standard-bitmap hollow-square-bits 6 8 0 fringe-align-center)
       (standard-bitmap vertical-bar-bits 13 8 0 fringe-align-center)
       (standard-bitmap horizontal-bar-bits 2 8 0 fringe-align-bottom)
       (standard-bitmap empty-line-bits 72 8 3 fringe-align-top)))

    (define *fringe-bitmaps* '())
    (define *max-used-fringe-bitmap* standard-fringe-bitmap-count)
    (define *fringe-faces* (make-hash-table))
    (define %dynamic-fringe-bitmaps
      (make-vector standard-fringe-bitmap-count #f))

    (define (register-standard-fringe-bitmaps!)
      ;; `fringe.el:46''s `(when (boundp 'fringe-bitmaps) ...)' block.
      ;; The list is pushed, so `empty-line' ends up first, as the C's
      ;; `Vfringe_bitmaps' is built.
      (let ((names '(question-mark exclamation-mark
                     left-arrow right-arrow up-arrow down-arrow
                     left-curly-arrow right-curly-arrow
                     large-circle
                     left-triangle right-triangle
                     top-left-angle top-right-angle
                     bottom-left-angle bottom-right-angle
                     left-bracket right-bracket
                     filled-rectangle hollow-rectangle
                     filled-square hollow-square
                     vertical-bar horizontal-bar
                     empty-line))
            (bn 1))
        (let loop ((rest names))
          (when (pair? rest)
            (put (car rest) 'fringe bn)
            (set! *fringe-bitmaps* (cons (car rest) *fringe-bitmaps*))
            (set! bn (+ bn 1))
            (loop (cdr rest))))))

    (define (lookup-fringe-bitmap bitmap)
      ;; `lookup_fringe_bitmap' (`fringe.c:504'): the `fringe' symbol
      ;; property, if it names a live bitmap; 0 otherwise.
      ;;--------------------------------------------------------------
      (let ((bn (get bitmap 'fringe)))
        (if (and (integer? bn)
                 (> bn 0)
                 (< bn *max-used-fringe-bitmap*)
                 (or (< bn standard-fringe-bitmap-count)
                     (and (< bn (vector-length %dynamic-fringe-bitmaps))
                          (vector-ref %dynamic-fringe-bitmaps bn))))
            bn
            0)))

    (define (get-fringe-bitmap-name bn)
      ;; `get_fringe_bitmap_name' (`fringe.c:530').
      ;;--------------------------------------------------------------
      (if (or (not (integer? bn)) (<= bn 0))
          #f
          (let loop ((rest *fringe-bitmaps*))
            (cond ((null? rest) bn)
                  ((eqv? (get (car rest) 'fringe) bn) (car rest))
                  (else (loop (cdr rest)))))))

    (define (get-fringe-bitmap-data bn)
      ;; `get_fringe_bitmap_data' (`fringe.c:556'). A user bitmap may
      ;; override a standard slot; only a missing one falls back to the
      ;; standard table, and a missing index to index 1
      ;; (`UNDEF_FRINGE_BITMAP').
      ;;--------------------------------------------------------------
      (cond
       ((and (integer? bn)
             (> bn 0)
             (< bn (vector-length %dynamic-fringe-bitmaps))
             (vector-ref %dynamic-fringe-bitmaps bn)))
       ((and (integer? bn) (> bn 0) (< bn standard-fringe-bitmap-count))
        (vector-ref standard-fringe-bitmaps bn))
       (else (vector-ref standard-fringe-bitmaps 1))))

    (define (ensure-fringe-capacity! n)
      (let ((old (vector-length %dynamic-fringe-bitmaps)))
        (when (>= n old)
          (let ((new (make-vector (+ old 20) #f)))
            (let loop ((i 0))
              (when (< i old)
                (vector-set! new i (vector-ref %dynamic-fringe-bitmaps i))
                (loop (+ i 1))))
            (set! %dynamic-fringe-bitmaps new)))))

    (define (destroy-fringe-bitmap bitmap)
      ;; `Fdestroy_fringe_bitmap' (`fringe.c:1394').
      ;;--------------------------------------------------------------
      (let ((n (lookup-fringe-bitmap bitmap)))
        (if (zero? n)
            #f
            (begin
              (hash-remove! *fringe-faces* n)
              (vector-set! %dynamic-fringe-bitmaps n #f)
              (when (>= n standard-fringe-bitmap-count)
                (set! *fringe-bitmaps* (delq bitmap *fringe-bitmaps*))
                (put bitmap 'fringe #f))
              (let loop ()
                (when (and (> *max-used-fringe-bitmap*
                              standard-fringe-bitmap-count)
                           (not (vector-ref %dynamic-fringe-bitmaps
                                            (- *max-used-fringe-bitmap* 1))))
                  (set! *max-used-fringe-bitmap*
                        (- *max-used-fringe-bitmap* 1))
                  (loop)))
              #f))))

    (define (define-fringe-bitmap bitmap bits . args)
      ;; `Fdefine_fringe_bitmap' (`fringe.c:1549'). BITS is a string or
      ;; a vector of row integers; HEIGHT/WIDTH/ALIGN are Emacs's
      ;; optionals. A non-nil PERIODIC makes the bitmap repeat by
      ;; turning it into a 255-row table, as the C does.
      ;;--------------------------------------------------------------
      (let* ((height-arg (if (>= (length args) 1) (list-ref args 0) #f))
             (width-arg (if (>= (length args) 2) (list-ref args 1) #f))
             (align-arg (if (>= (length args) 3) (list-ref args 2) #f))
             (h (cond ((string? bits) (string-length bits))
                      ((vector? bits) (vector-length bits))
                      (else (error "Wrong type argument: stringp, ~a" bits))))
             (height (cond ((not height-arg) h)
                           ((not (integer? height-arg))
                            (error "Wrong type argument: integerp, ~a"
                                   height-arg))
                           (else (max 0 (min height-arg 255)))))
             (fill1 (if (> height h) (quotient (- height h) 2) 0))
             (width (cond ((not width-arg) 8)
                          ((not (integer? width-arg))
                           (error "Wrong type argument: integerp, ~a"
                                  width-arg))
                          (else (max 1 (min width-arg 16)))))
             (period 0)
             (align fringe-align-center)
             (align-spec align-arg))
        (when (and (integer? width-arg) (not (= width-arg width)))
          (error "Args out of range: ~a, \"Width must be from 1 to 16\""
                 width-arg))
        (when (pair? align-spec)
          (when (and (pair? (cdr align-spec)) (cadr align-spec))
            (set! period height)
            (set! height 255))
          (set! align-spec (car align-spec)))
        (cond ((eq? align-spec 'top) (set! align fringe-align-top))
              ((eq? align-spec 'bottom) (set! align fringe-align-bottom))
              ((or (not align-spec) (eq? align-spec 'center)) #t)
              (else (error "Bad align argument")))
        (let* ((existing (lookup-fringe-bitmap bitmap))
               (n (if (> existing 0)
                      existing
                      (begin
                        (ensure-fringe-capacity! *max-used-fringe-bitmap*)
                        (let ((slot *max-used-fringe-bitmap*))
                          (set! *max-used-fringe-bitmap* (+ slot 1))
                          (ensure-fringe-capacity! *max-used-fringe-bitmap*)
                          (set! *fringe-bitmaps*
                                (cons bitmap *fringe-bitmaps*))
                          (put bitmap 'fringe slot)
                          slot))))
               (out (make-vector height 0)))
          (let loop ((j 0))
            (when (< j height)
              (let* ((k (- j fill1))
                     (v (if (and (>= k 0) (< k h))
                            (let ((elt (if (string? bits)
                                           (char->integer (string-ref bits k))
                                           (vector-ref bits k))))
                              (if (integer? elt) elt 0))
                            0)))
                (vector-set! out j v))
              (loop (+ j 1))))
          (ensure-fringe-capacity! n)
          ;; `init_fringe_bitmap' calls `destroy_fringe_bitmap' first,
          ;; so a redefinition also drops the old bitmap's face.
          (hash-remove! *fringe-faces* n)
          (vector-set! %dynamic-fringe-bitmaps n
                       (%make-fringe-bitmap out height width period align #t))
          (when (>= n *max-used-fringe-bitmap*)
            (set! *max-used-fringe-bitmap* (+ n 1)))
          bitmap)))

    (define (fringe-bitmap-face n)
      ;; `fringe_faces[n]' (`fringe.c:496'): the face reference the
      ;; bitmap is merged with the `fringe' face for, or #f for the
      ;; plain fringe face. The redisplay reads it in
      ;; `draw_fringe_bitmap_1'.
      ;;--------------------------------------------------------------
      (hash-ref *fringe-faces* n))

    (define (set-fringe-bitmap-face bitmap face)
      ;; `Fset_fringe_bitmap_face' (`fringe.c:1685').
      ;;--------------------------------------------------------------
      (let ((n (lookup-fringe-bitmap bitmap)))
        (if (zero? n)
            (error "Undefined fringe bitmap")
            (begin (hash-set! *fringe-faces* n face) #f))))

    ;;----------------------------------------------------------------
    ;; Buffer-local fringe state (`buffer.c:5573'-`:5663')
    ;;----------------------------------------------------------------

    (define-custom *fringe-indicator-alist*
      ;; The defaults `fringe.el:65'-`:84' installs at dump time - the
      ;; standard value, declared here rather than applied below (a
      ;; `setq' after the declaration left the standard nil and made
      ;; `customize-rogue' report this option at every startup).
      (list (cons 'truncation (list 'left-arrow 'right-arrow))
            (cons 'continuation (list 'left-curly-arrow 'right-curly-arrow))
            (cons 'overlay-arrow 'right-triangle)
            (cons 'up 'up-arrow)
            (cons 'down 'down-arrow)
            (cons 'top (list 'top-left-angle 'top-right-angle))
            (cons 'bottom (list 'bottom-left-angle 'bottom-right-angle
                                'top-right-angle 'top-left-angle))
            (cons 'top-bottom (list 'left-bracket 'right-bracket
                                    'top-right-angle 'top-left-angle))
            (cons 'empty-line 'empty-line)
            (cons 'unknown 'question-mark))
      "Mapping from logical to physical fringe indicator bitmaps.
The value is an alist where each element (INDICATOR . BITMAPS)
specifies the fringe bitmaps used to display a specific logical
fringe indicator."
      :type 'sexp
      :group 'fringe)

    (define (fringe-indicator-alist)
      (buffer-local-value (current-buffer) 'fringe-indicator-alist
                          (*fringe-indicator-alist*)))
    (define (set!fringe-indicator-alist value)
      (set-buffer-local-value! (current-buffer) 'fringe-indicator-alist value))

    (define-custom *fringe-cursor-alist*
      ;; `fringe.el''s default, for the same reason as the indicator
      ;; alist above.
      (list (cons 'box 'filled-rectangle)
            (cons 'hollow 'hollow-rectangle)
            (cons 'bar 'vertical-bar)
            (cons 'hbar 'horizontal-bar)
            (cons 'hollow-small 'hollow-square))
      "Mapping from logical to physical fringe cursor bitmaps."
      :type 'sexp
      :group 'fringe)

    (define (fringe-cursor-alist)
      (buffer-local-value (current-buffer) 'fringe-cursor-alist
                          (*fringe-cursor-alist*)))
    (define (set!fringe-cursor-alist value)
      (set-buffer-local-value! (current-buffer) 'fringe-cursor-alist value))

    (define-custom *indicate-empty-lines* #f
      "Visually indicate unused (\"empty\") screen lines after the buffer end.
If non-nil, a bitmap is displayed in the left fringe of a window
on graphical displays for each screen line that doesn't correspond
to any buffer text."
      :type 'boolean
      :group 'fringe)

    (define (indicate-empty-lines)
      (buffer-local-value (current-buffer) 'indicate-empty-lines
                          (*indicate-empty-lines*)))
    (define (set!indicate-empty-lines value)
      (set-buffer-local-value! (current-buffer) 'indicate-empty-lines value))

    (define-custom *indicate-buffer-boundaries* #f
      "Visually indicate buffer boundaries and scrolling.
If non-nil, the first and last line of the buffer are marked in the fringe
of a window on graphical displays with angle bitmaps, or if the window can be
scrolled, the top and bottom line of the window are marked with up and down
arrow bitmaps."
      :type 'sexp
      :group 'fringe)

    (define (indicate-buffer-boundaries)
      (buffer-local-value (current-buffer) 'indicate-buffer-boundaries
                          (*indicate-buffer-boundaries*)))
    (define (set!indicate-buffer-boundaries value)
      (set-buffer-local-value! (current-buffer) 'indicate-buffer-boundaries
                               value))

    (define-custom *overflow-newline-into-fringe* #t
      "Non-nil means that newline may flow into the right fringe.
This means that display lines that are exactly as wide as the window
\(not counting the final newline) will occupy only one screen line, by
showing (or hiding) the final newline in the right fringe; when point
is at the final newline, the cursor is shown in the right fringe.
If nil, also continue lines which are exactly as wide as the window."
      :type 'boolean
      :group 'fringe)

    (define (overflow-newline-into-fringe)
      (*overflow-newline-into-fringe*))

    ;;----------------------------------------------------------------
    ;; Logical -> physical (`fringe.c:715'-`:836')
    ;;----------------------------------------------------------------

    (define (fringe-local-or-default name default)
      ;; The buffer-local value when the buffer has one, else the
      ;; buffer default. `#f' is a value here, so `local-variable-p'
      ;; asks whether a binding exists rather than whether its value
      ;; is non-nil.
      ;;--------------------------------------------------------------
      (if (local-variable-p name (current-buffer))
          (buffer-local-value (current-buffer) name default)
          default))

    (define (get-logical-cursor-bitmap cursor)
      ;; `get_logical_cursor_bitmap' (`fringe.c:715').
      ;;--------------------------------------------------------------
      (let* ((local (fringe-local-or-default 'fringe-cursor-alist
                                            (*fringe-cursor-alist*)))
             (bm (and (pair? local) (assq cursor local))))
        (cond
         ((and bm (null? (cdr bm))) 0)
         ((and bm (lookup-fringe-bitmap (cdr bm))))
         (else
          (let ((g (assq cursor (*fringe-cursor-alist*))))
            (if (and g (not (null? (cdr g))))
                (lookup-fringe-bitmap (cdr g))
                0))))))

    (define (get-logical-fringe-bitmap bitmap right-p partial-p)
      ;; `get_logical_fringe_bitmap' (`fringe.c:738'). The local alist
      ;; is searched first; an entry is a single bitmap or a list
      ;; (LEFT RIGHT [PARTIAL-LEFT PARTIAL-RIGHT]); `t' means fall
      ;; through to the default alist and nil means no bitmap.
      ;;--------------------------------------------------------------
      (define missing (list 'missing))
      (define (slot v index)
        (if (pair? v)
            (if (< index (length v)) (list-ref v index) missing)
            missing))
      (define (single-or-missing v)
        (if (pair? v) missing v))
      (define (try v)
        (cond ((eq? v missing) #f)
              ((eq? v 't) #f)
              (else (cons #t (lookup-fringe-bitmap v)))))
      (define (try-slot v index)
        (let ((r (try (slot v index))))
          (and r (car r) r)))
      (define (try-value v)
        (let ((r (try v)))
          (and r (car r) r)))
      (let* ((local (fringe-local-or-default 'fringe-indicator-alist
                                            (*fringe-indicator-alist*)))
             (default (*fringe-indicator-alist*))
             (ix1 (if right-p 1 0))
             (ix2 (+ ix1 (if partial-p 2 0)))
             (bm1 (and (pair? local) (assq bitmap local)))
             (bm1v (and bm1 (cdr bm1)))
             (bm2 (and (pair? default) (assq bitmap default)))
             (bm2v (and bm2 (cdr bm2)))
             (ln1 (and (pair? bm1v) (length bm1v)))
             (ln2 (and (pair? bm2v) (length bm2v))))
        (define (fallback)
          ;; The C's second half: default partial, local plain, default
          ;; plain (which may be a single symbol).
          (or (and partial-p
                   (let* ((v (slot bm2v ix2)) (r (try v)))
                     (and r (car r) r)))
              (let* ((v (slot bm1v ix1)) (r (try v)))
                (and r (car r) r))
              (let* ((v (if (pair? bm2v) (slot bm2v ix1) bm2v))
                     (r (try v)))
                (and r (car r) r))
              (cons #t 0)))
        (cond
         ((not bm1) (cdr (fallback)))
         ((null? bm1v) 0)
         ((pair? bm1v)
          (if (and partial-p (> (or ln1 0) ix2))
              (let ((r (try (slot bm1v ix2))))
                (if (and r (car r)) (cdr r) (cdr (fallback))))
              (if (and (not partial-p) (> (or ln1 0) ix1))
                  (let ((r (try (slot bm1v ix1))))
                    (if (and r (car r)) (cdr r) (cdr (fallback))))
                  (cdr (fallback)))))
         (else
          (let ((r (try bm1v)))
            (if (and r (car r)) (cdr r) (cdr (fallback))))))))

    ;;----------------------------------------------------------------
    ;; `fringe-bitmaps-at-pos' (`fringe.c:1708')
    ;;----------------------------------------------------------------

    (define (fringe-bitmaps-at-pos . args)
      ;; Return (LEFT RIGHT OV) for the current matrix row containing
      ;; POS in WINDOW, or #f when POS is not visible.
      ;;--------------------------------------------------------------
      (let* ((pos (if (and (pair? args) (car args)) (car args) #f))
             (w (if (and (pair? args) (pair? (cdr args)) (cadr args))
                    (cadr args)
                    (selected-window)))
             (ed (window-buffer w))
             (p (or pos (window-point w))))
        (if (or (not (window-live-p w))
                (not (integer? p))
                (< p (buffer-beg ed))
                (> p (buffer-z ed)))
            (if (and pos (not (integer? p)))
                (error "Args out of range")
                #f)
            (let* ((m (window-current-matrix w))
                   (n (and m (glyph-matrix-height m))))
              (let loop ((i 0))
                (if (or (not n) (>= i n))
                    #f
                    (let ((row (glyph-matrix-row-ref m i)))
                      (if (and row
                               (>= p (display-pos-pos (glyph-row-start row)))
                               (let ((endp (display-pos-pos (glyph-row-end row))))
                                 (or (< p endp)
                                     (and (= p endp)
                                          (glyph-row-for-charpos-p row p)))))
                          (let ((left (get-fringe-bitmap-name
                                       (glyph-row-left-fringe-bitmap row)))
                                (right (get-fringe-bitmap-name
                                        (glyph-row-right-fringe-bitmap row)))
                                (ov (glyph-row-overlay-arrow-bitmap row)))
                            (list left right
                                  (cond ((= ov 0) #f)
                                        ((< ov 0) #t)
                                        (else (get-fringe-bitmap-name ov)))))
                          (loop (+ i 1))))))))))

    (define (fringe-bitmap-p symbol)
      ;; `fringe.el:87'. It returns the `fringe' property itself, which
      ;; is the bitmap index (a non-nil number), not merely t.
      ;;--------------------------------------------------------------
      (let ((n (get symbol 'fringe)))
        (and (integer? n) (> n 0) n)))

    ;;----------------------------------------------------------------
    ;; `fringe.el': styles and commands
    ;;----------------------------------------------------------------

    (defgroup fringe ()
      "Window fringes."
      :version "22.1"
      :group 'frames)

    (define fringe-styles
      '(("default" . #f)
        ("no-fringes" . 0)
        ("right-only" . (0 . #f))
        ("left-only" . (#f . 0))
        ("half-width" . (4 . 4))
        ("minimal" . (1 . 1))))

    (define fringe-mode-explicit #f)
    ;; ^ `fringe.el:96'. A plain variable (Emacs `defvar`s it).

    (define (fringe--check-style style)
      ;; `fringe.el:120'. A style is nil, an integer, or a cons of two
      ;; nil-or-integer widths.
      ;;--------------------------------------------------------------
      (or (not style)
          (integer? style)
          (and (pair? style)
               (or (not (car style)) (integer? (car style)))
               (or (not (cdr style)) (integer? (cdr style))))
          (error "Invalid fringe style `~a'" style)))

    (define (set-fringe-mode-1 ignore value)
      ;; `fringe.el:100'.
      ;;--------------------------------------------------------------
      (set-fringe-mode value))

    (define (set-fringe-mode value)
      ;; `fringe.el:106'.
      ;;--------------------------------------------------------------
      (fringe--check-style value)
      (*fringe-mode* value)
      (when fringe-mode-explicit
        (modify-all-frames-parameters
         (list (cons 'left-fringe (if (pair? value) (car value) value))
               (cons 'right-fringe (if (pair? value) (cdr value) value)))))
      value)

    (define (fringe-mode-value)
      ;; Emacs has both a `fringe-mode' variable and command (a Lisp-2);
      ;; this is a Lisp-1, so the variable is the starred parameter and
      ;; this is its accessor. The command keeps the Emacs name.
      ;;--------------------------------------------------------------
      (*fringe-mode*))

    (define (set-fringe-mode-value! value)
      (*fringe-mode* value))

    (define (fringe-mode-initialize symbol standard)
      ;; `fringe.el:130': take account of explicit `left-fringe'/
      ;; `right-fringe' entries in `default-frame-alist'.
      ;;--------------------------------------------------------------
      (let* ((left-pair (assq 'left-fringe (*default-frame-alist*)))
             (right-pair (assq 'right-fringe (*default-frame-alist*)))
             (left (and left-pair (cdr left-pair)))
             (right (and right-pair (cdr right-pair))))
        (if (or left-pair right-pair)
            (let ((value (cons left right)))
              (*fringe-mode* (cond ((and (not left) (not right)) #f)
                                   ((and (eqv? left 0) (eqv? right 0)) -1)
                                   (else value))))
            (custom-initialize-reset symbol standard))))

    (define-custom *fringe-mode* #f
      "Default appearance of fringes on all frames.
The Lisp value should be one of the following:
- nil, which means the default width (8 pixels).
- a cons cell (LEFT . RIGHT), where LEFT and RIGHT are respectively
  the left and right fringe widths in pixels, or nil (meaning the
  default width).
- a single integer, which specifies the pixel widths of both fringes."
      :type 'sexp
      :group 'fringe
      :initialize fringe-mode-initialize
      :set set-fringe-mode-1)

    (set! fringe-mode-explicit #t)

    (define *fringe-completing-read-function*
      (make-parameter
       (lambda (prompt collection require-match)
         (error "No minibuffer is available for `fringe-query-style'"))))

    (define (set-fringe-completing-read-function! function)
      (*fringe-completing-read-function* function))

    (define (fringe-query-style . args)
      ;; `fringe.el:212'. It prompts through the minibuffer library's
      ;; `completing-read', installed as a seam because this library is
      ;; below the minibuffer.
      ;;--------------------------------------------------------------
      (let* ((all-frames (if (pair? args) (car args) #f))
             (mode ((*fringe-completing-read-function*)
                    (string-append
                     "Select fringe mode for "
                     (if all-frames "all frames" "selected frame")
                     ": ")
                    fringe-styles #t))
             (style (assoc (string-downcase (if (string? mode) mode ""))
                           fringe-styles)))
        (cond
         (style (cdr style))
         ((not (eqv? 0 (cdr (or (assq 'left-fringe
                                     (if all-frames
                                         (*default-frame-alist*)
                                         (frame-parameters)))
                               (cons 'left-fringe 0)))))
          0)
         (else #f))))

    (define-command (fringe-mode . rest)
      "Set the default appearance of fringes on all frames."
      (interactive (list (fringe-query-style 'all-frames)))
      (set-fringe-mode (if (pair? rest) (car rest) #f)))

    (define-command (set-fringe-style . rest)
      "Set the default appearance of fringes on the selected frame."
      (interactive (list (fringe-query-style)))
      (let ((mode (if (pair? rest) (car rest) #f)))
        (fringe--check-style mode)
        (modify-frame-parameters
         (selected-frame)
         (list (cons 'left-fringe (if (pair? mode) (car mode) mode))
               (cons 'right-fringe (if (pair? mode) (cdr mode) mode))))))

    (define (fringe-columns side . args)
      ;; `fringe.el:311': the width in columns, rounded up unless REAL.
      ;;--------------------------------------------------------------
      (let* ((real (if (pair? args) (car args) #f))
             (pixels (or (if (eq? side 'left) (car (window-fringes))
                             (cadr (window-fringes)))
                         0))
             (unit (frame-char-width (selected-frame))))
        (if real
            (/ pixels (exact->inexact (max 1 unit)))
            (ceiling (/ pixels (max 1 unit))))))

    (define (fringe-custom-set-bitmap symbol value)
      ;; `fringe.el:328': copy VALUE's `fringe' property onto SYMBOL and
      ;; force a redisplay.
      ;;--------------------------------------------------------------
      (let ((old (get symbol 'fringe)))
        (put symbol 'fringe (get value 'fringe))
        (force-window-update)
        value))

    (register-standard-fringe-bitmaps!)
    (*overflow-newline-into-fringe-function* overflow-newline-into-fringe)

    ;; The one seam the command layer needs: the minibuffer's
    ;; `completing-read'. It is installed by `(schemacs minibuffer)',
    ;; which is above this library.
    ))
