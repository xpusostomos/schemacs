(import
 (scheme base)
 (only (guile) setvbuf inexact->exact)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (prefix (schemacs color) c:)
 (prefix (schemacs xfaces) xf:)
 (only (schemacs faces) *window-system*))

;; Unbuffered output, so a run that hangs shows where it got to.
(setvbuf (current-output-port) 'none)

;; Tests for `(schemacs color)', which mirrors GNU Emacs's
;; `lisp/color.el'.  Every expectation was measured on Emacs 31.1 first
;; (in batch, where `color-values' uses the terminal's table for names
;; and the numeric forms exactly as the X server would).
;;
;; Floats are compared as millionths, so a last-bit difference in a
;; trig or `expt' result does not make a test flaky; the formulas and
;; arguments are Emacs's.

(define (e6 x)
  ;; A number as an integer count of millionths.
  ;;--------------------------------------------------------------
  (inexact->exact (round (* x 1000000))))

(define (e6l xs)
  ;; A list of floats as millionths.
  ;;--------------------------------------------------------------
  (map e6 xs))

(test-begin "schemacs_editor_color")

;;----------------------------------------------------------------
;; color-values and color-name-to-rgb
;;----------------------------------------------------------------

(test-equal "color-values on the terminal matches Emacs 31.1"
  '((65535 65535 65535)
    (65535 0 65535)
    (65535 65535 65535)
    (65535 0 0)
    #f
    #f)
  (list (xf:color-values "white")
        (xf:color-values "#ffff1122eecc")
        (xf:color-values "#fff")
        (xf:color-values "red")
        (xf:color-values "unspecified-bg")
        (xf:color-values "no-such-color-xyz")))

(test-equal "color-values on a window-system frame uses the X11 table"
  '((65535 4386 61132) (65535 35980 0) (65535 35980 0) #f)
  (parameterize ((*window-system* 'pgtk))
    (list (xf:color-values "#ffff1122eecc")
          (xf:color-values "DarkOrange")
          (xf:color-values "dark orange")
          (xf:color-values "no-such-color-xyz"))))

(test-equal "color-name-to-rgb normalises the components to 1.0"
  '(#t #t #t)
  (let ((white (c:color-name-to-rgb "white"))
        (hex (c:color-name-to-rgb "#ffff1122eecc"))
        (unspec (c:color-name-to-rgb 'unspecified)))
    (list (equal? (e6l white) '(1000000 1000000 1000000))
          (equal? (e6l hex) '(1000000 0 1000000))
          (null? unspec))))

;;----------------------------------------------------------------
;; Hex, complements, blending, gradients
;;----------------------------------------------------------------

(test-equal "color-rgb-to-hex"
  '("#7fff0000ffff" "#7f00ff" "#000000000000")
  (list (c:color-rgb-to-hex 0.5 0.0 1.0)
        (c:color-rgb-to-hex 0.5 0.0 1.0 2)
        (c:color-rgb-to-hex 0.0 0.0 0.0)))

(test-equal "color-complement and color-complement-hex"
  '(0.0 0.0 0.0 1.0 1.0 1.0 "#000000000000" "#ffffffffffff")
  (append (c:color-complement "white")
          (c:color-complement "black")
          (list (c:color-complement-hex "white")
                (c:color-complement-hex "black"))))

(test-equal "color-blend with an explicit alpha and the default"
  '(750000 375000 750000 500000 250000 500000)
  (append (e6l (c:color-blend '(1 0.5 1) '(0 0 0) 0.75))
          (e6l (c:color-blend '(1 0.5 1) '(0 0 0)))))

(test-equal "color-gradient interpolates between START and STOP"
  '((250000 250000 250000)
    (500000 500000 500000)
    (750000 750000 750000))
  (map e6l (c:color-gradient '(0.0 0.0 0.0) '(1.0 1.0 1.0) 3)))

;;----------------------------------------------------------------
;; HSV and HSL
;;----------------------------------------------------------------

(test-equal "color-hue-to-rgb"
  '(200000 100000)
  (list (e6 (c:color-hue-to-rgb 0.1 0.2 0.4))
        (e6 (c:color-hue-to-rgb 0.1 0.2 (/ 2.0 3)))))

(test-equal "color-hsl-to-rgb"
  '(180000 420000 420000)
  (e6l (c:color-hsl-to-rgb 0.5 0.4 0.3)))

(test-equal "color-rgb-to-hsv"
  '(3665191 666667 600000)
  (e6l (c:color-rgb-to-hsv 0.2 0.4 0.6)))

(test-equal "color-rgb-to-hsl"
  '(583333 500000 400000)
  (e6l (c:color-rgb-to-hsl 0.2 0.4 0.6)))

(test-equal "color-rgb-to-hsv for grey is hue and saturation zero"
  '(0 0 500000)
  (e6l (c:color-rgb-to-hsv 0.5 0.5 0.5)))

;;----------------------------------------------------------------
;; CIE XYZ, L*a*b*, xyY, L*C*h
;;----------------------------------------------------------------

(test-equal "color-srgb-to-xyz and color-xyz-to-srgb round trip"
  '(149008 145827 89574 933728 564098 550101)
  (append (e6l (c:color-srgb-to-xyz 0.5 0.4 0.3))
          (e6l (c:color-xyz-to-srgb 0.5 0.4 0.3))))

(test-equal "color-xyz-to-lab with the default white point"
  '(69469531 35226275 17216319)
  (e6l (c:color-xyz-to-lab 0.5 0.4 0.3)))

(test-equal "color-xyz-to-lab with an explicit white point"
  '(69469531 33299130 4602321)
  (e6l (c:color-xyz-to-lab 0.5 0.4 0.3 '(0.9642 1.0 0.8249))))

(test-equal "color-lab-to-xyz both white points"
  '(453437 407494 225179 459995 407494 170608)
  (append (e6l (c:color-lab-to-xyz 70.0 20.0 30.0))
          (e6l (c:color-lab-to-xyz 70.0 20.0 30.0 '(0.9642 1.0 0.8249)))))

(test-equal "color-srgb-to-lab and color-lab-to-srgb"
  '(53240185 80097075 67200917 999991 82 -24)
  (append (e6l (c:color-srgb-to-lab 1.0 0.0 0.0))
          (e6l (c:color-lab-to-srgb 53.24079414130722
                                    80.09245959641109
                                    67.20319651585301))))

(test-equal "color-xyz-to-xyy and color-xyy-to-xyz"
  '(416667 333333 400000 666667 500000 500000)
  (append (e6l (c:color-xyz-to-xyy 0.5 0.4 0.3))
          (e6l (c:color-xyy-to-xyz 0.4 0.3 0.5))))

(test-equal "color-lab-to-lch and color-lch-to-lab"
  '(50000000 36055513 982794 50000000 20000000 30000000)
  (append (e6l (c:color-lab-to-lch 50 20 30))
          (e6l (c:color-lch-to-lab 50 36.05551275463989 0.982793723247329))))

;; Test pair from Sharma et al. (2005), the CIEDE2000 reference set.
(test-equal "color-cie-de2000 reference distance"
  2042460
  (e6 (c:color-cie-de2000 '(50 2.6772 -79.7751) '(50 0 -82.7485))))

(test-equal "color-cie-de2000 of identical colours is zero"
  0
  (e6 (c:color-cie-de2000 '(50 20 30) '(50 20 30))))

;;----------------------------------------------------------------
;; Oklab
;;----------------------------------------------------------------

(test-equal "color-srgb-to-oklab and color-oklab-to-srgb"
  '(627983 224849 125797 1000015 -743 -885)
  (append (e6l (c:color-srgb-to-oklab 1.0 0.0 0.0))
          (e6l (c:color-oklab-to-srgb 0.6279553606145516
                                      0.22486306106597398
                                      0.1258462985307351))))

(test-equal "color-xyz-to-oklab and color-oklab-to-xyz"
  '(750251 106255 43943 167344 114803 14173)
  (append (e6l (c:color-xyz-to-oklab 0.5 0.4 0.3))
          (e6l (c:color-oklab-to-xyz 0.5 0.1 0.1))))

;;----------------------------------------------------------------
;; Saturation and lightness
;;----------------------------------------------------------------

(test-equal "color-clamp"
  '(0 1000000 500000)
  (map e6 (list (c:color-clamp -1.2)
                (c:color-clamp 3)
                (c:color-clamp 0.5))))

(test-equal "color-saturate-name and color-desaturate-name"
  '("#ffff00000000" "#e66519991999")
  (list (c:color-saturate-name "red" 20)
        (c:color-desaturate-name "red" 20)))

(test-equal "color-lighten-name and color-darken-name"
  '("#ffff33333333" "#cccc00000000")
  (list (c:color-lighten-name "red" 20)
        (c:color-darken-name "red" 20)))

(test-equal "saturate/desaturate/lighten/darken HSL helpers"
  '(500000 600000 300000 500000 200000 300000 500000 400000 650000 500000 400000 150000)
  (append (map e6 (c:color-saturate-hsl 0.5 0.4 0.3 20))
          (map e6 (c:color-desaturate-hsl 0.5 0.4 0.3 20))
          (map e6 (c:color-lighten-hsl 0.5 0.4 0.3 50))
          (map e6 (c:color-darken-hsl 0.5 0.4 0.3 50))))

(test-end "schemacs_editor_color")
