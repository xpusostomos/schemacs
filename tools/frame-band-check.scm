;; The frame's bottom band must keep the minibuffer's last-line ink.
;;
;; A Gtk window's allocation need not be a whole number of text rows.
;; The minibuffer window's box reaches the allocation's bottom by
;; design, so the `allocation - line-height * grid-rows' pixels below
;; the whole-cell grid are the bottom of its last row. `render!` fills
;; that band at the start of every redisplay with the frame's
;; background, and the row diff then skips a row that did not change -
;; so filling it erased the bottom half of the minibuffer's last line:
;; the user's "the bottom half of the letters is missing".
;;
;; The fix passes the windows' furthest pixel edges (`covered-bottom'
;; and `covered-right') to `fill-frame-remainder!', so the band is only
;; painted where no window reaches. This check renders the offscreen
;; Gtk display four times - the first draws the row over the band, the
;; later ones are the skipped-row case - and requires ink from the
;; row's `g' descenders to survive in the band.
;;
;; It is a tool rather than a suite because it must be the *only* thing
;; its process renders: an in-process pgtk test redraws the row through
;; other paths (`pgtk-test.scm`'s checks passed with the bug put back,
;; measured), so the skipped-row state a real editor lives in cannot be
;; relied on there.
;;
;;     guile --no-auto-compile -L . -s tools/frame-band-check.scm
;;
;; Exit 0 when the band keeps its ink; exit 1 (with the band's darkest
;; pixel) when it does not. Run it after touching `fill-frame-remainder!',
;; the band's call site in `xdisp.scm', or the pixel window model.
;;-------------------------------------------------------------
(import
 (scheme base)
 (only (guile) setvbuf delete-file getpid)
 (only (oop goops) make slot-set!)
 (only (cairo) cairo-image-surface-create-from-png
       cairo-image-surface-get-data cairo-image-surface-get-stride)
 (prefix (only (schemacs ui gtk pgtk)
               <pgtk-display> initialize-pgtk-faces! pgtk-write-screenshot!)
         pt:)
 (prefix (schemacs dispnew) dn:)
 (prefix (only (schemacs buffer) get-buffer-create with-current-buffer) bf:)
 (prefix (schemacs frame) fr:)
 (prefix (schemacs xdisp) xd:)
 (prefix (schemacs editfns) ef:))

(setvbuf (current-output-port) 'none)

(define (new-display)
  (let ((d (make pt:<pgtk-display>)))
    (dn:current-display d)
    (pt:initialize-pgtk-faces! d)
    d))

(define (pixel-reader path)
  ;; `(PIXEL X Y)' giving `(R G B)'; premultiplied ARGB32, little-endian.
  (let* ((surf (cairo-image-surface-create-from-png path))
         (data (cairo-image-surface-get-data surf))
         (stride (inexact->exact
                  (round (cairo-image-surface-get-stride surf)))))
    (lambda (x y)
      (let ((i (+ (* y stride) (* x 4))))
        (list (bytevector-u8-ref data (+ i 2))
              (bytevector-u8-ref data (+ i 1))
              (bytevector-u8-ref data i))))))

(define d (new-display))
(slot-set! d 'allocated-size (cons 741 489))   ; 24 rows + a 9-pixel band
(define ed (bf:get-buffer-create "frame-band-check-body"))
(bf:with-current-buffer ed (ef:insert "band\n"))
(define frame (fr:new-frame ed))
(define prompt (bf:get-buffer-create " *Minibuf-band-check*"))
(bf:with-current-buffer prompt (ef:insert "gggggggggg"))

(parameterize ((fr:*current-frame* frame))
  (fr:sync-frame-size! frame)
  (fr:set!frame-message frame "")
  (parameterize ((fr:*minibuffer* #t))
    (fr:set-window-buffer! (fr:frame-minibuffer-window frame) prompt)
    (let loop ((i 0))
      (when (< i 4)
        (dn:set-windows-or-buffers-changed! #f)
        (dn:set-update-mode-lines! #f)
        (fr:set-frame-garbaged! frame #f)
        (xd:render! frame)
        ((@@ (schemacs xdisp) mark-window-display-accurate-1)
         (fr:frame-minibuffer-window frame) #t)
        (loop (+ i 1))))))

(define path (string-append "/tmp/schemacs-frame-band-"
                            (number->string (getpid)) ".png"))
(pt:pgtk-write-screenshot! d path)
(define s (pixel-reader path))
(delete-file path)

(define (band-darkest)
  (let loop ((x 1) (best 255))
    (if (> x 120)
        best
        (loop (+ x 1)
              (let yloop ((y 482) (best best))
                (if (> y 488)
                    best
                    (yloop (+ y 1)
                           (min best (car (s x y))))))))))

(let ((darkest (band-darkest)))
  (if (< darkest 200)
      (begin
        (display "ok: the frame band keeps the minibuffer's ink (darkest ")
        (display darkest)
        (display ")")
        (newline)
        (exit 0))
      (begin
        (display "FAIL: the frame band erased the minibuffer's last line ")
        (display "(darkest ")
        (display darkest)
        (display ", expected ink below 200)")
        (newline)
        (exit 1))))
