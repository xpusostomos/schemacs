;; Tests for `(schemacs ansi-color)' - the SGR translation Magit's
;; process filter and its diff/log buffers use. Every expectation was
;; measured on Emacs 31.1 (`emacs -Q --batch`) first.

(import (scheme base)
        (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs ansi-color)
              ansi-color-apply ansi-color-filter-apply
              ansi-color-apply-on-region *ansi-color-apply-face-function*
              ansi-color-apply-overlay-face
              ansi-color-apply-text-property-face
              ansi-color--code-as-hex ansi-color--face-vec-face
              ansi-color--ensure-context
              ansi-color-context set!ansi-color-context
              ansi-color-context-region set!ansi-color-context-region
              *ansi-color-bold-is-bright* *ansi-color-faces-vector*
              ansi-color-basic-faces-vector)
        (only (schemacs textprop) get-text-property)
        (only (schemacs buffer)
              get-buffer-create with-current-buffer current-buffer
              overlays-in overlay-get set-buffer-modified-p)
        (only (schemacs editfns) insert buffer-string point-min point-max)
        (only (schemacs files) kill-buffer)
        (only (schemacs faces) facep)
        (only (schemacs data) make-bool-vector))

(test-begin "schemacs_ansi_color")

;;----------------------------------------------------------------------
;; SGR parameter to colour
;;----------------------------------------------------------------------
(test-equal "codes below 16 have no hex"
  (list #f #f) (list (ansi-color--code-as-hex 0)
                     (ansi-color--code-as-hex 15)))
(test-equal "the 6x6x6 cube"
  (list "#000000" "#00005F" "#0000FF" "#005F00")
  (list (ansi-color--code-as-hex 16) (ansi-color--code-as-hex 17)
        (ansi-color--code-as-hex 21) (ansi-color--code-as-hex 22)))
(test-equal "the grey ramp"
  (list "#080808" "#121212" "#EEEEEE")
  (list (ansi-color--code-as-hex 232) (ansi-color--code-as-hex 233)
        (ansi-color--code-as-hex 255)))
(test-equal "the 24-bit escape"
  (list "#000000" "#000001")
  (list (ansi-color--code-as-hex 256) (ansi-color--code-as-hex 257)))

;;----------------------------------------------------------------------
;; Strings
;;----------------------------------------------------------------------
(let ((s (ansi-color-apply "a\033[31mred\033[0m b")))
  (test-equal "apply strips the sequences" "ared b" s)
  (test-equal "the coloured run carries the face at its start"
    '(:foreground "red3") (get-text-property 1 'font-lock-face s))
  (test-equal "and at its end"
    '(:foreground "red3") (get-text-property 3 'font-lock-face s))
  (test-equal "the text before it has no face"
    #f (get-text-property 0 'font-lock-face s))
  (test-equal "the text after it has no face"
    #f (get-text-property 4 'font-lock-face s)))

(test-equal "filter-apply removes the sequences"
  "xy z" (ansi-color-filter-apply "x\033[31my\033[0m z"))

;; Two calls with a sequence split across them: the context carries the
;; partial sequence, as `ansi-color-context' documents.
(set!ansi-color-context #f)
(test-equal "a partial sequence is carried over"
  (list "a" "red")
  (list (ansi-color-filter-apply "a\033[3")
        (ansi-color-filter-apply "1mred")))
(set!ansi-color-context #f)

;;----------------------------------------------------------------------
;; Regions, with both face functions
;;----------------------------------------------------------------------
(let ((b (get-buffer-create "*ansi-color-test*")))
  (with-current-buffer b
    (set!ansi-color-context-region #f)
    (insert "a\033[31mred\033[0m b")
    (ansi-color-apply-on-region (point-min) (point-max))
    (test-equal "the region loses the sequences" "ared b" (buffer-string))
    (let ((faces (map (lambda (o) (overlay-get o 'face))
                      (overlays-in (point-min) (point-max)))))
      (test-equal "the overlay carries the colour"
        '((:foreground "red3")) faces)))
  (with-current-buffer b (set-buffer-modified-p #f))
  (kill-buffer b))

(let ((b (get-buffer-create "*ansi-color-prop*")))
  (with-current-buffer b
    (set!ansi-color-context-region #f)
    (parameterize ((*ansi-color-apply-face-function*
                    ansi-color-apply-text-property-face))
      (insert "a\033[32mgreen\033[0m b")
      (ansi-color-apply-on-region (point-min) (point-max)))
    (test-equal "the text-property face function colours the text"
      '(:foreground "green3") (get-text-property 2 'font-lock-face)))
  (with-current-buffer b (set-buffer-modified-p #f))
  (kill-buffer b))
(set!ansi-color-context-region #f)

;;----------------------------------------------------------------------
;; The faces and the basic vector
;;----------------------------------------------------------------------
(test-assert "the SGR faces exist"
             (and (facep 'ansi-color-bold) (facep 'ansi-color-red)
                  (facep 'ansi-color-bright-white)))
(test-assert "the basic face vector is the eight faces"
             (and (= 8 (vector-length ansi-color-basic-faces-vector))
                  (eq? (vector-ref ansi-color-basic-faces-vector 1)
                       'ansi-color-bold)))
(test-equal "the bold-is-bright default is nil" #f (*ansi-color-bold-is-bright*))
(test-assert "the obsolete faces vector holds eight faces"
             (= 8 (vector-length (*ansi-color-faces-vector*))))

;;----------------------------------------------------------------------
;; The face vector
;;----------------------------------------------------------------------
(let ((fv (list (make-bool-vector 8 #f) 1 4)))
  (test-assert "the face vector answers the foreground and background"
               (let ((f (ansi-color--face-vec-face fv)))
                 (and (list? f)
                      (equal? (list-ref f 0) '(:background "blue2"))
                      (equal? (list-ref f 1) '(:foreground "red3"))))))

(test-end "schemacs_ansi_color")
