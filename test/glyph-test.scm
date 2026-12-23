(import (scheme base)
        (only (srfi 64) test-begin test-end test-equal test-assert)
        (only (schemacs glyph)
              make-glyph glyph? %glyph-char glyph-charpos set-glyph-charpos!
              glyph-object set-glyph-object! glyph-face-id glyph-pixel-width
              glyph-ascent glyph-descent glyph-multibyte? glyph-padding?
              glyph-voffset glyph-type glyph-type-char glyph-char->string
              glyph-equal? glyph-char-and-face-equal?))

(test-begin "schemacs_editor_glyph_struct")

(test-equal "a glyph's character is an integer code point"
  65 (%glyph-char (make-glyph 65 3 9 glyph-type-char #f 0)))

(let ((g (make-glyph 65 3 9 glyph-type-char #f 0)))
  (test-equal "the carried Emacs fields default to zero/nil"
    (list 0 #f 65 3 9 0 0 0 #t #f 0 glyph-type-char)
    (list (glyph-charpos g) (glyph-object g) (%glyph-char g)
          (glyph-face-id g) (glyph-pixel-width g)
          (glyph-ascent g) (glyph-descent g) (glyph-voffset g)
          (glyph-multibyte? g) (glyph-padding? g) 0 (glyph-type g)))
  (set-glyph-charpos! g 7)
  (set-glyph-object! g 'buffer)
  (test-equal "charpos and object are writable"
    (list 7 'buffer)
    (list (glyph-charpos g) (glyph-object g))))

(test-assert "glyphs compare by character, face, frame and padding"
  (and (glyph-equal? (make-glyph 65 3 9 glyph-type-char #f 0)
                     (make-glyph 65 3 9 glyph-type-char #f 0))
       (not (glyph-equal? (make-glyph 65 3 9 glyph-type-char #f 0)
                          (make-glyph 66 3 9 glyph-type-char #f 0)))
       (glyph-char-and-face-equal?
        (make-glyph 65 3 9 glyph-type-char #f 0)
        (make-glyph 65 3 9 glyph-type-char #f 0))))

(test-equal "glyph-char->string converts code points at the backend boundary"
  (list "A" "�" "�")
  (list (glyph-char->string 65)
        (glyph-char->string #x3FFFE9)
        (glyph-char->string #xD800)))

(test-end "schemacs_editor_glyph_struct")
