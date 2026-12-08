(define-library (schemacs core cursor-sensor)
  ;; GNU Emacs's `lisp/emacs-lisp/cursor-sensor.el' - "Handle the
  ;; `cursor-sensor-functions' text property" and the `cursor-intangible'
  ;; property that keeps point outside hidden text. `magit-section.el'
  ;; requires the library and calls `cursor-sensor-move-to-tangible' from
  ;; its `post-command-hook' entry; the rest is carried because a package
  ;; that requires this one may use it.
  ;;
  ;; **The one representational substitution**: Emacs passes the *window*
  ;; as the OBJECT of `get-pos-property'/`get-char-property' so that
  ;; window-specific overlays are consulted. This tree's property
  ;; functions take a buffer or string, so a window is replaced by its
  ;; buffer - which sees every overlay except one carrying a `window'
  ;; property (nothing here makes one).
  ;;
  ;; Not carried: `cursor-sensor--detect''s error demotion uses the
  ;; tree's `with-demoted-errors' (a message, as Emacs).
  ;; `cursor-intangible-mode' and `cursor-sensor-mode' are ordinary
  ;; buffer-local minor modes; their state is the generated
  ;; `MODE-variable' buffer-local slot.

  (import (scheme base)
          (only (schemacs buffer) current-buffer with-current-buffer)
          (only (schemacs frame)
                *post-command-hook* selected-window set-window-point
                window-buffer window-point window-parameter
                set-window-parameter)
          (only (schemacs editfns)
                get-pos-property point-min point-max with-demoted-errors)
          (only (schemacs textprop)
                get-char-property next-single-char-property-change
                previous-single-char-property-change)
          (only (schemacs marker)
                copy-marker marker-buffer marker-position move-marker)
          (only (schemacs simple) *pre-redisplay-functions*)
          (only (schemacs subr) add-hook remove-hook)
          (only (schemacs core easy-mmode) define-minor-mode)
          (only (schemacs core syntax-macros) dolist))

  (export cursor-sensor-inhibit cursor-sensor--intangible-p
          cursor-sensor-tangible-pos cursor-sensor-move-to-tangible
          cursor-sensor--move-to-tangible
          cursor-intangible-mode cursor-sensor-mode cursor-sensor--detect)

  (begin

    (define cursor-sensor-inhibit #f)
    ;; ^ GNU Emacs's `cursor-sensor-inhibit' (`cursor-sensor.el:65'):
    ;; "When non-nil, suspend `cursor-sensor-mode' and
    ;; `cursor-intangible-mode'. By convention, this is a list of
    ;; symbols where each symbol stands for the \"cause\" of the
    ;; suspension." A `defvar', so a plain variable.

    (define (%cursor-sensor-object window)
      ;; The OBJECT the property functions take: the window passed
      ;; through Emacs would select its buffer; this tree's property
      ;; lookup takes the buffer directly (see the header).
      (if window (window-buffer window) (current-buffer)))

    (define (%cs-functions value)
      ;; A `cursor-sensor-functions' value as a list: Emacs's nil is
      ;; `#f' *and* `()' here, and `memq'/`dolist' need the list.
      (if (pair? value) value '()))

    (define (cursor-sensor--intangible-p pos . window-arg)
      ;; `cursor-sensor.el:70': is POS intangible? "If we're right
      ;; between two different intangible thingies, we can stop here."
      (let* ((window (and (pair? window-arg) (car window-arg)))
             (object (%cursor-sensor-object window))
             (p (get-pos-property pos 'cursor-intangible object)))
        (if p
            (let ((a (get-char-property pos 'cursor-intangible object))
                  (b (if (> pos (point-min))
                         (get-char-property (- pos 1) 'cursor-intangible object)
                         #f)))
              (if (and a b (not (eq? a b)))
                  #f
                  p))
            p)))

    (define (cursor-sensor-tangible-pos curpos window)
      ;; `cursor-sensor.el:87': "Return the nearest position that is
      ;; not intangible", preferring to preserve the motion's direction.
      (if (not (cursor-sensor--intangible-p curpos window))
          #f
          (let ((object (%cursor-sensor-object window)))
            ;; "Find the two nearest tangible positions."
            (let ((nextpos curpos)
                  (prevpos curpos)
                  (oldpos (window-parameter window 'cursor-intangible--last-point)))
              (let loop-next ()
                (let ((go
                       (if (>= nextpos (point-max))
                           (if (cursor-sensor--intangible-p nextpos window)
                               (begin (set! nextpos #f) #f)
                               #f)
                           (begin
                             (set! nextpos
                                   (if (get-char-property nextpos
                                                          'cursor-intangible
                                                          object)
                                       (next-single-char-property-change
                                        nextpos 'cursor-intangible object
                                        (point-max))
                                       (+ nextpos 1)))
                             (cursor-sensor--intangible-p nextpos window)))))
                  (when go (loop-next))))
              (let loop-prev ()
                (let ((go
                       (if (<= prevpos (point-min))
                           (if (cursor-sensor--intangible-p prevpos window)
                               (begin (set! prevpos #f) #f)
                               #f)
                           (begin
                             (set! prevpos
                                   (if (get-char-property (- prevpos 1)
                                                          'cursor-intangible
                                                          object)
                                       (previous-single-char-property-change
                                        prevpos 'cursor-intangible object
                                        (point-min))
                                       (- prevpos 1)))
                             (cursor-sensor--intangible-p prevpos window)))))
                  (when go (loop-prev))))
              ;; "Pick the preferred one depending on the direction of
              ;; the motion."
              (cond
               ((and oldpos (< oldpos curpos))
                (or (and prevpos (< oldpos prevpos) prevpos) ;Prefer shorter motion.
                    nextpos prevpos))
               ((and oldpos (> oldpos curpos))
                (or (and nextpos (> oldpos nextpos) nextpos) ;Prefer shorter motion.
                    prevpos nextpos))
               (else
                (or (and prevpos nextpos
                         (< (- nextpos curpos) (- curpos prevpos))
                         nextpos)
                    prevpos nextpos)))))))

    (define (cursor-sensor-move-to-tangible window)
      ;; `cursor-sensor.el:132'.
      (let* ((curpos (window-point window))
             (newpos (cursor-sensor-tangible-pos curpos window)))
        (when newpos (set-window-point window newpos))
        (set-window-parameter window 'cursor-intangible--last-point
                              (or newpos curpos))))

    (define (cursor-sensor--move-to-tangible window)
      ;; `cursor-sensor.el:139'.
      (unless cursor-sensor-inhibit
        (cursor-sensor-move-to-tangible window)))

    (define-minor-mode cursor-intangible-mode
      "Keep cursor outside of any `cursor-intangible' text property."
      (if (cursor-intangible-mode-variable)
          (add-hook *pre-redisplay-functions*
                    cursor-sensor--move-to-tangible #f #t)
          (remove-hook *pre-redisplay-functions*
                       cursor-sensor--move-to-tangible #t)))

    (define (cursor-sensor--detect . window-arg)
      ;; `cursor-sensor.el:154': call the `cursor-sensor-functions' of
      ;; the position point entered, left or moved inside.
      (let ((window (or (and (pair? window-arg) (car window-arg))
                        (selected-window))))
        (with-demoted-errors "cursor-sensor--detect: ~s"
          (with-current-buffer (window-buffer window)
            (unless cursor-sensor-inhibit
              (let* ((point (window-point window))
                     (object (current-buffer))
                     ;; "It's often desirable to make the
                     ;; `cursor-sensor-functions' property non-sticky on
                     ;; both ends, so we can't use just `get-pos-property'"
                     (new (or (get-pos-property point 'cursor-sensor-functions
                                                object)
                              (get-char-property point 'cursor-sensor-functions
                                                 object)
                              (if (<= (point-min) point)
                                  #f
                                  (get-char-property (- point 1)
                                                     'cursor-sensor-functions
                                                     object))))
                     (old (window-parameter window 'cursor-sensor--last-state))
                     (oldposmark (and (pair? old) (car old)))
                     (oldpos (or (and oldposmark (marker-position oldposmark))
                                 (point-min)))
                     (start (min oldpos point))
                     (end (max oldpos point)))
                (if (and old oldposmark
                         (not (eq? (marker-buffer oldposmark) (current-buffer))))
                    (set-cdr! old '())
                    #f)
                (if (and (not new)
                         (or (not (pair? old))
                             (null? (%cs-functions (cdr old)))))
                    #f
                    (let ((missing-p
                           (lambda (f)
                             ;; "Non-nil if F is missing somewhere
                             ;; between START and END."
                             (let loop ((pos start) (missing #f))
                               (let ((next (next-single-char-property-change
                                            pos 'cursor-sensor-functions
                                            object end)))
                                 (if (< next end)
                                     (loop next
                                           (if (memq f (get-char-property
                                                        next
                                                        'cursor-sensor-functions
                                                        object))
                                               missing
                                               #t))
                                     missing))))))
                      (dolist (f (%cs-functions (and (pair? old) (cdr old))))
                        (unless (and (memq f (%cs-functions new))
                                     (not (missing-p f)))
                          (f window oldpos 'left)))
                      (dolist (f (%cs-functions new))
                        (let ((op (cond
                                   ((or (not (memq f (%cs-functions
                                                      (and (pair? old) (cdr old)))))
                                        (missing-p f))
                                    'entered)
                                   ((not (= start end)) 'moved)
                                   (else #f))))
                          (when op
                            (f window oldpos op))))))
                ;; "Remember current state for next time."
                (if old
                    (begin (move-marker (car old) point)
                           (set-cdr! old (%cs-functions new)))
                    (set-window-parameter window 'cursor-sensor--last-state
                                          (cons (copy-marker point)
                                                (%cs-functions new))))))))))

    (define-minor-mode cursor-sensor-mode
      "Handle the `cursor-sensor-functions' text property.
This property should hold a list of functions which react to the motion
of the cursor.  They're called with three arguments (WINDOW OLDPOS DIR)
where WINDOW is the affected window, OLDPOS is the last known position of
the cursor and DIR can be `entered', `left', or `moved' depending on whether
the cursor is entering the area covered by the text-property property,
leaving it, or just moving inside of it."
      (if (cursor-sensor-mode-variable)
          (begin
            ;; "Also add ourselves to `post-command-hook' because
            ;; `pre-redisplay-functions' are sometimes called too late"
            (add-hook *post-command-hook* cursor-sensor--detect #f #t)
            (add-hook *pre-redisplay-functions* cursor-sensor--detect #f #t))
          (begin
            (remove-hook *post-command-hook* cursor-sensor--detect #t)
            (remove-hook *pre-redisplay-functions* cursor-sensor--detect #t))))
    )
)
