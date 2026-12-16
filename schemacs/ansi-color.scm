(define-library (schemacs ansi-color)
  ;; GNU Emacs's `lisp/ansi-color.el' - the SGR translation Magit's
  ;; process filter and its diff/log buffers use.
  ;;
  ;; The file's modern half is ported: the faces and colour tables, the
  ;; SGR parameter parser and face-vector updater, `ansi-color-apply'
  ;; (string, via text properties), `ansi-color-filter-apply',
  ;; `ansi-color-apply-on-region' (the overlay or text-property face
  ;; function), and the comint/compilation hooks around them.
  ;;
  ;; **Not carried**, each an obsolete or XEmacs-only path in Emacs:
  ;; `ansi-color-apply-sequence' / `ansi-color-parse-sequence' (obsolete
  ;; since 29.1, superseded by `ansi-color--update-face-vec'; carried
  ;; here anyway because they are the documented old API),
  ;; `ansi-color-make-face'/`-make-extent'/`-freeze-overlay'/
  ;; `-set-extent-face'/`-make-color-map'/`-map-update'/`-get-face-1'
  ;; (the ancient color-map and XEmacs extent paths),
  ;; `ansi-color-map' and `ansi-color-apply-face-function' is here.
  ;;
  ;; A `defcustom` here is a parameter named `*...*` and is read/set by
  ;; calling it, like every parameter in this tree (AGENTS.md).
  ;;------------------------------------------------------------

  (import (scheme base)
          (only (guile) set-car!)
          (only (schemacs custom) defgroup define-custom)
          (only (schemacs faces) defface face-foreground face-background)
          (only (schemacs data)
                make-bool-vector bool-vector-intersection aref aset
                string-to-number mod /=)
          (only (schemacs search)
                string-match match-beginning match-end match-string
                re-search-forward)
          (only (schemacs textprop) put-text-property)
          (only (schemacs editfns)
                delete-region point point-min point-min-marker goto-char
                format save-excursion char-before)
          (only (schemacs buffer)
                make-overlay overlay-put current-buffer
                buffer-local-value set-buffer-local-value! *inhibit-read-only*)
          (only (schemacs marker)
                copy-marker marker-position set-marker)
          (only (schemacs process)
                process-mark get-buffer-process)
          (only (schemacs command) define-command)
          (only (schemacs subr) car-safe)
          (only (schemacs fns) delete concat %substring)
          (only (schemacs eval) funcall))

  (export ansi-color-bold ansi-color-faint ansi-color-italic
          ansi-color-underline ansi-color-slow-blink ansi-color-fast-blink
          ansi-color-inverse ansi-color-black ansi-color-red
          ansi-color-green ansi-color-yellow ansi-color-blue
          ansi-color-magenta ansi-color-cyan ansi-color-white
          ansi-color-bright-black ansi-color-bright-red
          ansi-color-bright-green ansi-color-bright-yellow
          ansi-color-bright-blue ansi-color-bright-magenta
          ansi-color-bright-cyan ansi-color-bright-white
          *ansi-color-faces-vector* *ansi-color-names-vector*
          *ansi-color-bold-is-bright* *ansi-color-for-comint-mode*
          *ansi-color-for-compilation-mode*
          ansi-color-basic-faces-vector ansi-color-normal-colors-vector
          ansi-color-bright-colors-vector
          *ansi-color-apply-face-function*
          ansi-color-apply-face-function
          set!ansi-color-apply-face-function
          ansi-color-control-seq-regexp ansi-color--control-seq-fragment-regexp
          ansi-color-parameter-regexp
          ansi-color-for-comint-mode-on ansi-color-for-comint-mode-off
          ansi-color-for-comint-mode-filter ansi-color-process-output
          ansi-color-compilation-filter
          *comint-last-output-start-function*
          *compilation-filter-start-function*
          ansi-color-context set!ansi-color-context ansi-color-filter-apply
          ansi-color-apply ansi-color-context-region
          set!ansi-color-context-region ansi-color-filter-region
          ansi-color-apply-on-region ansi-color-apply-overlay-face
          ansi-color-apply-text-property-face
          ansi-color-parse-sequence ansi-color-apply-sequence
          ansi-color--update-face-vec ansi-color--face-vec-face
          ansi-color--ensure-context ansi-color--code-as-hex)

  (begin

    (defgroup ansi-colors ()
      "Translating SGR control sequences to faces.
This translation effectively colorizes strings and regions based upon
SGR control sequences embedded in the text.  SGR (Select Graphic
Rendition) control sequences are defined in section 8.3.117 of the
ECMA-48 standard (identical to ISO/IEC 6429).")

    (defface 'ansi-color-bold
      '((#t :inherit bold))
      "Face used to render bold text."
      ':group 'ansi-colors)

    (defface 'ansi-color-faint
      '((#t :weight light))
      "Face used to render faint text."
      ':group 'ansi-colors)

    (defface 'ansi-color-italic
      '((#t :inherit italic))
      "Face used to render italic text."
      ':group 'ansi-colors)

    (defface 'ansi-color-underline
      '((#t :inherit underline))
      "Face used to render underlined text."
      ':group 'ansi-colors)

    (defface 'ansi-color-slow-blink
      '((#t :box (:line-width -1)))
      "Face used to render slowly blinking text."
      ':group 'ansi-colors)

    (defface 'ansi-color-fast-blink
      '((#t :box (:line-width -1)))
      "Face used to render rapidly blinking text."
      ':group 'ansi-colors)

    (defface 'ansi-color-inverse
      '((#t :inverse-video #t))
      "Face used to render inverted video text."
      ':group 'ansi-colors)

    (defface 'ansi-color-black
      '((#t :foreground "black" :background "black"))
      "Face used to render black color code." ':group 'ansi-colors)

    (defface 'ansi-color-red
      '((#t :foreground "red3" :background "red3"))
      "Face used to render red color code." ':group 'ansi-colors)

    (defface 'ansi-color-green
      '((#t :foreground "green3" :background "green3"))
      "Face used to render green color code." ':group 'ansi-colors)

    (defface 'ansi-color-yellow
      '((#t :foreground "yellow3" :background "yellow3"))
      "Face used to render yellow color code." ':group 'ansi-colors)

    (defface 'ansi-color-blue
      '((#t :foreground "blue2" :background "blue2"))
      "Face used to render blue color code." ':group 'ansi-colors)

    (defface 'ansi-color-magenta
      '((#t :foreground "magenta3" :background "magenta3"))
      "Face used to render magenta color code." ':group 'ansi-colors)

    (defface 'ansi-color-cyan
      '((#t :foreground "cyan3" :background "cyan3"))
      "Face used to render cyan color code." ':group 'ansi-colors)

    (defface 'ansi-color-white
      '((#t :foreground "grey90" :background "gray90"))
      "Face used to render white color code." ':group 'ansi-colors)

    (defface 'ansi-color-bright-black
      '((#t :foreground "gray30" :background "gray30"))
      "Face used to render bright black color code." ':group 'ansi-colors)

    (defface 'ansi-color-bright-red
      '((#t :foreground "red2" :background "red2"))
      "Face used to render bright red color code." ':group 'ansi-colors)

    (defface 'ansi-color-bright-green
      '((#t :foreground "green2" :background "green2"))
      "Face used to render bright green color code." ':group 'ansi-colors)

    (defface 'ansi-color-bright-yellow
      '((#t :foreground "yellow2" :background "yellow2"))
      "Face used to render bright yellow color code." ':group 'ansi-colors)

    (defface 'ansi-color-bright-blue
      '((#t :foreground "blue1" :background "blue1"))
      "Face used to render bright blue color code." ':group 'ansi-colors)

    (defface 'ansi-color-bright-magenta
      '((#t :foreground "magenta2" :background "magenta2"))
      "Face used to render bright magenta color code." ':group 'ansi-colors)

    (defface 'ansi-color-bright-cyan
      '((#t :foreground "cyan2" :background "cyan2"))
      "Face used to render bright cyan color code." ':group 'ansi-colors)

    (defface 'ansi-color-bright-white
      '((#t :foreground "white" :background "white"))
      "Face used to render bright white color code." ':group 'ansi-colors)

    (define-custom *ansi-color-faces-vector*
      #(default bold default italic underline success warning error)
      "Faces used for SGR control sequences determining a face.
This vector holds the faces used for SGR control sequence parameters 0
to 7.

This variable is obsolete.  To customize the display of faces used by
ansi-color, change `ansi-color-FACE', e.g. `ansi-color-bold'."
      :type '(vector face face face face face face face face)
      :group 'ansi-colors)

    (define-custom *ansi-color-names-vector*
      #("black" "red3" "green3" "yellow3" "blue2" "magenta3" "cyan3" "gray90")
      "Colors used for SGR control sequences determining a color.
This variable holds the colors used for SGR control sequence parameters
30 to 37 (foreground colors) and 40 to 47 (background colors)."
      :type '(vector color color color color color color color color)
      :group 'ansi-colors)

    (define ansi-color-basic-faces-vector
      #(nil ansi-color-bold ansi-color-faint ansi-color-italic
        ansi-color-underline ansi-color-slow-blink ansi-color-fast-blink
        ansi-color-inverse))

    (define ansi-color-normal-colors-vector
      #(ansi-color-black ansi-color-red ansi-color-green ansi-color-yellow
        ansi-color-blue ansi-color-magenta ansi-color-cyan ansi-color-white))

    (define ansi-color-bright-colors-vector
      #(ansi-color-bright-black ansi-color-bright-red
        ansi-color-bright-green ansi-color-bright-yellow
        ansi-color-bright-blue ansi-color-bright-magenta
        ansi-color-bright-cyan ansi-color-bright-white))

    (define-custom *ansi-color-bold-is-bright* #f
      "If set to non-nil, combining ANSI bold and a color produces the bright
version of that color."
      :type 'boolean
      :group 'ansi-colors)

    (define ansi-color-control-seq-regexp
      "\x1b\\[[\x30-\x3F]*[\x20-\x2F]*[\x40-\x7E]")

    (define ansi-color--control-seq-fragment-regexp
      "\x1b\\[[\x30-\x3F]*[\x20-\x2F]*\\|\x1b")

    (define ansi-color-parameter-regexp "\\([0-9]*\\)[m;]")

    (define-custom *ansi-color-for-comint-mode* #t
      "Determines what to do with comint output.
If nil, do nothing.
If the symbol `filter', then filter all SGR control sequences.
If anything else (such as t), then translate SGR control sequences
into text properties."
      :type '(choice (const :tag "Do nothing" nil)
                     (const :tag "Filter" filter)
                     (const :tag "Translate" t))
      :group 'ansi-colors)

    (define-custom *ansi-color-for-compilation-mode* #t
      "Determines what to do with compilation output.
If nil, do nothing.

If the symbol `filter', then filter all ANSI graphical control
sequences.

If anything else (such as t), then translate ANSI graphical
control sequences into text properties."
      :type '(choice (const :tag "Do nothing" nil)
                     (const :tag "Filter" filter)
                     (other :tag "Translate" t))
      :group 'ansi-colors)


    (define-command (ansi-color-for-comint-mode-on)
      "Set `ansi-color-for-comint-mode' to t."
      (interactive)
      (*ansi-color-for-comint-mode* #t))

    (define-command (ansi-color-for-comint-mode-off)
      "Set `ansi-color-for-comint-mode' to nil."
      (interactive)
      (*ansi-color-for-comint-mode* #f))

    (define-command (ansi-color-for-comint-mode-filter)
      "Set `ansi-color-for-comint-mode' to symbol `filter'."
      (interactive)
      (*ansi-color-for-comint-mode* 'filter))

    ;; **Two seams, because of the import graph.** Emacs's
    ;; `ansi-color-process-output` reads comint's
    ;; `comint-last-output-start`, and its compilation filter reads
    ;; compile's `compilation-filter-start`. This library is below both
    ;; - comint requires ansi-color, as Emacs's does, so importing them
    ;; back would be a cycle - and the two values arrive through
    ;; parameters the owners install as they load.
    (define *comint-last-output-start-function*
      (make-parameter
       (lambda ()
         (error "ansi-color: load `(schemacs comint)' first"))))
    (define *compilation-filter-start-function*
      (make-parameter
       (lambda ()
         (error "ansi-color: load `(schemacs progmodes compile)' first"))))

    (define (ansi-color-process-output ignored)
      "Maybe translate SGR control sequences of comint output into text properties."
      (let* ((start ((*comint-last-output-start-function*)))
             (process (get-buffer-process (current-buffer)))
             (start-marker (if (and start (marker-position start))
                               start
                               (point-min-marker)))
             (end-marker (and process (process-mark process))))
        (when end-marker
          (cond ((not (*ansi-color-for-comint-mode*)) #f)
                ((eq? (*ansi-color-for-comint-mode*) 'filter)
                 (ansi-color-filter-region start-marker end-marker))
                (else
                 (ansi-color-apply-on-region start-marker end-marker))))))

    (define (ansi-color-compilation-filter)
      "Maybe translate SGR control sequences into text properties."
      (parameterize ((*inhibit-read-only* #t))
        (let ((start ((*compilation-filter-start-function*))))
          (cond ((not (*ansi-color-for-compilation-mode*)) #f)
                ((eq? (*ansi-color-for-compilation-mode*) 'filter)
                 (ansi-color-filter-region start (point)))
                (else
                 (ansi-color-apply-on-region start (point)))))))

    (define *ansi-color-context* (make-parameter #f))
    ;; ^ The global default of the buffer-local `ansi-color-context`.

    (define (ansi-color-context)
      (buffer-local-value (current-buffer) *ansi-color-context*
                          (*ansi-color-context*)))
    (define (set!ansi-color-context value)
      (set-buffer-local-value! (current-buffer) *ansi-color-context* value))

    (define (ansi-color-filter-apply string)
      "Filter out all ANSI control sequences from STRING."
      (let* ((context (ansi-color--ensure-context 'ansi-color-context #f))
             (start 0) (end 0) (result '()))
        (set! string (concat (cadr context) string))
        (set-car! (cdr context) "")
        (let loop ()
          (set! end (string-match ansi-color-control-seq-regexp string start))
          (when end
            (set! result (cons (%substring string start end) result))
            (set! start (match-end 0))
            (loop)))
        (let ((fragment ""))
          (set! result
                (cons (%substring string start
                                 (let ((pos (string-match
                                             (string-append "\\(?:"
                                                            ansi-color--control-seq-fragment-regexp
                                                            "\\)\\'")
                                             string start)))
                                   (if pos
                                       (begin (set! fragment (%substring string pos))
                                              pos)
                                       #f)))
                      result))
          (set-car! (cdr context) fragment))
        (apply concat (reverse result))))

    (define (ansi-color-apply string)
      "Translate SGR control sequences in STRING into text properties."
      (let* ((context (ansi-color--ensure-context 'ansi-color-context #f))
             (face-vec (car context))
             (start 0) (end 0) (result '()))
        (set! string (concat (cadr context) string))
        (set-car! (cdr context) "")
        (let loop ()
          (set! end (string-match ansi-color-control-seq-regexp string start))
          (when end
            (let ((esc-end (match-end 0)))
              (let ((face (ansi-color--face-vec-face face-vec)))
                (when face
                  (put-text-property start end 'font-lock-face face string)))
              (set! result (cons (%substring string start end) result))
              (set! start (match-end 0))
              (when (char=? (string-ref string (- esc-end 1)) #\m)
                (let ((cur-pos end))
                  (ansi-color--update-face-vec
                   face-vec
                   (lambda ()
                     (let ((m (and (< cur-pos (string-length string))
                                   (string-match ansi-color-parameter-regexp
                                                 string cur-pos))))
                       (if m
                           (begin
                             (set! cur-pos (match-end 0))
                             (if (<= cur-pos esc-end)
                                 (string-to-number (match-string 1 string))
                                 (begin (set! cur-pos (string-length string))
                                        #f)))
                           #f)))))))
            (loop)))
        (let ((face (ansi-color--face-vec-face face-vec)))
          (when face
            (put-text-property start (string-length string)
                               'font-lock-face face string)))
        (let ((pos (string-match
                    (string-append "\\(?:" ansi-color--control-seq-fragment-regexp
                                   "\\)\\'")
                    string start)))
          (if pos
              (begin
                (set-car! (cdr context) (%substring string pos))
                (set! result (cons (%substring string start pos) result)))
              (set! result (cons (%substring string start) result))))
        (apply concat (reverse result))))

    (define (ansi-color--ensure-context context-sym position)
      "Return CONTEXT-SYM's value as a valid context."
      (let ((context (if (eq? context-sym 'ansi-color-context)
                         (ansi-color-context)
                         (ansi-color-context-region))))
        (if context
            (if position
                (let ((marker (cadr context)))
                  (unless (marker-position marker)
                    (set-marker marker position))
                  context)
                context)
            (let ((new (list (list (make-bool-vector 8 #f) #f #f)
                             (if position (copy-marker position) ""))))
              (if (eq? context-sym 'ansi-color-context)
                  (set!ansi-color-context new)
                  (set!ansi-color-context-region new))
              new))))

    (define (ansi-color--face-vec-face face-vec)
      "Return the face corresponding to FACE-VEC."
      (let* ((basic-faces (car face-vec))
             (colors (cdr face-vec))
             (bright (and (*ansi-color-bold-is-bright*) (aref basic-faces 1)))
             (faces '()))
        (let ((fg (car colors)))
          (when fg
            (set! faces
                  (cons (list ':foreground
                              (or (ansi-color--code-as-hex fg)
                                  (face-foreground
                                   (aref (if (or bright (>= fg 8))
                                             ansi-color-bright-colors-vector
                                             ansi-color-normal-colors-vector)
                                         (mod fg 8))
                                   #f 'default)))
                        faces))))
        (let ((bg (cadr colors)))
          (when bg
            (set! faces
                  (cons (list ':background
                              (or (ansi-color--code-as-hex bg)
                                  (face-background
                                   (aref (if (or bright (>= bg 8))
                                             ansi-color-bright-colors-vector
                                             ansi-color-normal-colors-vector)
                                         (mod bg 8))
                                   #f 'default)))
                        faces))))
        (let loop ((i 7))
          (when (>= i 0)
            (when (aref basic-faces i)
              (set! faces (cons (aref ansi-color-basic-faces-vector i) faces)))
            (loop (- i 1))))
        (if (and (pair? faces) (pair? (cdr faces))) faces (car-safe faces))))

    (define (ansi-color--code-as-hex color)
      "Convert COLOR to a hexadecimal string, or nil if it is under 16."
      (cond ((< color 16) #f)
            ((>= color 256) (format "#%06X" (- color 256)))
            ((>= color 232)
             (format "#%06X" (* #x010101 (+ 8 (* 10 (- color 232))))))
            (else
             (let ((color (- color 16)) (res 0) (frac (* 6 6)))
               (let loop ()
                 (when (<= 1 frac)
                   (set! res (* res #x000100))
                   (let ((n (mod (quotient color frac) 6)))
                     (unless (zero? n)
                       (set! res (+ res #x37 (* #x28 n)))))
                   (set! frac (quotient frac 6))
                   (loop)))
               (format "#%06X" res)))))

    (define *ansi-color-context-region* (make-parameter #f))

    (define (ansi-color-context-region)
      (buffer-local-value (current-buffer) *ansi-color-context-region*
                          (*ansi-color-context-region*)))
    (define (set!ansi-color-context-region value)
      (set-buffer-local-value! (current-buffer) *ansi-color-context-region*
                               value))

    (define (ansi-color-filter-region begin end)
      "Filter out all ANSI control sequences from region BEGIN to END."
      (let* ((end-marker (copy-marker end))
             (context (ansi-color--ensure-context 'ansi-color-context-region begin))
             (start (cadr context)))
        (save-excursion
          (goto-char start)
          (let loop ()
            (when (re-search-forward ansi-color-control-seq-regexp end-marker #t)
              (delete-region (match-beginning 0) (match-end 0))
              (loop)))
          (set-marker start (point))
          (let loop ()
            (when (re-search-forward ansi-color--control-seq-fragment-regexp
                                     end-marker #t)
              (loop)))
          (if (and (/= (point) start) (= (point) (marker-position end-marker)))
              (set-marker start (match-beginning 0))
              (set-marker start #f)))))

    (define (ansi-color-apply-on-region begin end . preserve-arg)
      "Translate SGR control sequences in BEGIN..END into overlays or properties."
      (let* ((preserve (and (pair? preserve-arg) (car preserve-arg)))
             (context (ansi-color--ensure-context 'ansi-color-context-region begin))
             (face-vec (car context))
             (start-marker (cadr context))
             (end-marker (copy-marker end)))
        (save-excursion
          (goto-char (marker-position start-marker))
          (let loop ()
            (when (re-search-forward ansi-color-control-seq-regexp end-marker #t)
              (let ((esc-beg (match-beginning 0))
                    (esc-end (point)))
                (let ((old-start (marker-position start-marker)))
                  (set-marker start-marker esc-end)
                  (funcall (ansi-color-apply-face-function)
                           old-start esc-beg
                           (ansi-color--face-vec-face face-vec)))
                (when (char=? (char-before esc-end) #\m)
                  (goto-char esc-beg)
                  (ansi-color--update-face-vec
                   face-vec
                   (lambda ()
                     (if (re-search-forward ansi-color-parameter-regexp
                                            esc-end #t)
                         (string-to-number (match-string 1))
                         #f))))
                (if preserve
                    (overlay-put (make-overlay esc-beg esc-end) 'invisible #t)
                    (delete-region esc-beg esc-end)))
              (loop)))
          (let loop ()
            (when (re-search-forward ansi-color--control-seq-fragment-regexp
                                     end-marker #t)
              (loop)))
          (if (and (/= (point) (marker-position start-marker))
                   (= (point) (marker-position end-marker)))
              (begin
                (goto-char (match-beginning 0))
                (funcall (ansi-color-apply-face-function)
                         start-marker (point)
                         (ansi-color--face-vec-face face-vec))
                (set-marker start-marker (point)))
              (let ((faces (ansi-color--face-vec-face face-vec)))
                (funcall (ansi-color-apply-face-function)
                         start-marker end-marker faces)
                (set-marker start-marker (and faces end-marker)))))
        (set-marker end-marker #f)))

    (define (ansi-color-apply-overlay-face beg end face)
      "Make an overlay from BEG to END and apply face FACE."
      (when face
        (overlay-put (make-overlay beg end) 'face face)))

    (define (ansi-color-apply-text-property-face beg end face)
      "Apply face FACE to the text from BEG to END with a text property."
      (when face
        (put-text-property beg end 'font-lock-face face)))

    (define *ansi-color-apply-face-function*
      (make-parameter ansi-color-apply-overlay-face))
    ;; ^ The global default (Emacs's defcustom).  `shell-mode`
    ;; `setq-local`s it, so the reader a buffer-local value first, as
    ;; `defcustom` + `make-local-variable` would.
    (define (ansi-color-apply-face-function)
      (buffer-local-value (current-buffer) '*ansi-color-apply-face-function*
                          (*ansi-color-apply-face-function*)))
    (define (set!ansi-color-apply-face-function v)
      (set-buffer-local-value! (current-buffer) '*ansi-color-apply-face-function*
                               v))

    (define (ansi-color-parse-sequence escape-sequence)
      "Return the list of SGR parameters in ESCAPE-SEQUENCE."
      (let ((i 0) (codes '()))
        (let loop ()
          (let ((m (string-match ansi-color-parameter-regexp escape-sequence i)))
            (when m
              (set! i (match-end 0))
              (set! codes (cons (string-to-number (match-string 1 escape-sequence))
                                codes))
              (loop))))
        (reverse codes)))

    (define (ansi-color-apply-sequence escape-sequence codes)
      "Apply ESCAPE-SEQUENCE to CODES and return the new list of codes."
      (let ((new-codes (ansi-color-parse-sequence escape-sequence)))
        (let loop ()
          (when (pair? new-codes)
            (let* ((new (car new-codes))
                   (q (quotient new 10)))
              (set! new-codes (cdr new-codes))
              (cond
             ((= q 0)
              (unless (memq new '(0 8 9))
                (set! codes (cons new (delete new codes)))))
             ((= q 2)
              (unless (memq new '(20 26 28 29))
                (set! codes
                      (delete (- new 20)
                              (cond ((= new 22) (delete 1 codes))
                                    ((= new 25) (delete 6 codes))
                                    (else codes))))))
             ((memv q '(3 4 9 10))
              (let ((r (mod new 10)))
                (unless (= r 8)
                  (let ((beg '()))
                    (let pop ()
                      (when (and (pair? codes)
                                 (/= q (quotient (car codes) 10)))
                        (set! beg (cons (car codes) beg))
                        (set! codes (cdr codes))
                        (pop)))
                    (set! codes (append (reverse beg) (cdr codes)))
                    (unless (= r 9)
                      (set! codes (cons new codes)))))))
               (else #f)))
            (loop)))
        codes))

    (define (%ansi-zero-bool) (make-bool-vector 8 #f))

    (define (ansi-color--update-face-vec face-vec iterator)
      "Apply escape sequences to FACE-VEC."
      (let ((basic-faces (car face-vec))
            (colors (cdr face-vec))
            (new #f) (q #f) (do-clear #f))
        (let loop ()
          (set! new (iterator))
          (when new
            (set! q (quotient new 10))
            (cond
             ((= q 0)
              (if (memq new '(0 8 9))
                  (set! do-clear #t)
                  (aset basic-faces new #t)))
             ((= q 2)
              (if (memq new '(20 26 28 29))
                  (set! do-clear #t)
                  (begin
                    (aset basic-faces (- new 20) #f)
                    (aset basic-faces
                          (cond ((= new 22) 1) ((= new 25) 6) (else 0))
                          #f))))
             ((memv q '(3 4 9 10))
              (let* ((r (mod new 10))
                     (cell (if (memv q '(3 9)) colors (cdr colors))))
                (cond
                 ((= r 8)
                  (let ((sub (iterator)))
                    (cond
                     ((= sub 5)
                      (let ((v (iterator)))
                        (set-car! cell v)
                        (set! new v)
                        (set! do-clear (or (not v) (>= v 256)))))
                     ((= sub 2)
                      (let ((red (iterator)) (green (iterator)) (blue (iterator)))
                        (if (and red green blue
                                 (let ((v (+ (* #x010000 red)
                                             (* #x000100 green)
                                             (* #x000001 blue))))
                                   (set! new v)
                                   (<= v #xFFFFFF)))
                            (set-car! cell (+ 256 new))
                            (set! do-clear #t))))
                     (else (set! do-clear #t)))))
                 ((= r 9) (set-car! cell #f))
                 (else (set-car! cell (+ (if (memv q '(3 4)) 0 8) r))))))
             (else (set! do-clear #t)))
            (when do-clear
              (set! do-clear #f)
              (bool-vector-intersection basic-faces (%ansi-zero-bool) basic-faces)
              (set-car! colors #f)
              (set-car! (cdr colors) #f))
            (loop)))))))
