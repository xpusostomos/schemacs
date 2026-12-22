(define-library (schemacs color)
  ;; GNU Emacs's `lisp/color.el`: color manipulation - conversions between
  ;; RGB, HSV, HSL, CIE XYZ, L*a*b*, L*C*h and Oklab, plus complements,
  ;; blending, gradients, saturation/lightening and the CIEDE2000
  ;; distance.
  ;;
  ;; `color-values' is `faces.el''s function, placed in `(schemacs
  ;; xfaces)' like `defined-colors' (there is no X client here); this
  ;; library imports it from there.  The constants from `float-sup.el'
  ;; (`float-pi', the degree conversions) come from `(schemacs core
  ;; float-sup)'.
  ;;
  ;; Named departures:
  ;;   * `color-cie-ε' and `color-cie-κ' are spelled `color-cie-epsilon'
  ;;     and `color-cie-kappa' here, and `L*a*b*' local names are ASCII;
  ;;     the algorithms and numbers are Emacs's.
  ;;   * `format' is this tree's Emacs-style formatter (`editfns.scm'),
  ;;     which accepts floats for `%x' and truncates them as Emacs does.
  ;;   * `degrees-to-radians' is a procedure in `(schemacs core
  ;;     float-sup)' rather than Emacs's constant+macro pair.

  (import
    (scheme base)
    (scheme inexact)
    (only (schemacs core float-sup) float-pi degrees-to-radians)
    (only (guile) caddr)
    (only (schemacs core syntax-macros) push dotimes)
    (only (schemacs data) mod)
    (only (schemacs floatfns) float)
    (only (schemacs editfns) format)
    (only (schemacs fns) mapcar nreverse nth)
    (only (schemacs xfaces) color-values))

  (export
   color-name-to-rgb
   color-rgb-to-hex
   color-complement
   color-blend
   color-gradient
   color-hue-to-rgb
   color-hsl-to-rgb
   color-complement-hex
   color-rgb-to-hsv
   color-rgb-to-hsl
   color-srgb-to-xyz
   color-xyz-to-srgb
   color-d75-xyz
   color-d65-xyz
   color-d55-xyz
   color-d50-xyz
   color-cie-epsilon
   color-cie-kappa
   color-xyz-to-lab
   color-lab-to-xyz
   color-srgb-to-lab
   color-lab-to-srgb
   color-xyz-to-xyy
   color-xyy-to-xyz
   color-lab-to-lch
   color-lch-to-lab
   color-cie-de2000
   color-oklab-to-xyz
   color-xyz-to-oklab
   color-oklab-to-srgb
   color-srgb-to-oklab
   color-clamp
   color-saturate-hsl
   color-saturate-name
   color-desaturate-hsl
   color-desaturate-name
   color-lighten-hsl
   color-lighten-name
   color-darken-hsl
   color-darken-name)

  (begin

    (define (color-name-to-rgb color . args)
      ;; GNU Emacs's `color-name-to-rgb' (`color.el:38'): "Convert COLOR
      ;; string to a list of normalized RGB components."  "COLOR should
      ;; be a color name (e.g. \"white\") or an RGB triplet string (e.g.
      ;; \"#ffff1122eecc\")."  Emacs's `color-values' maximum is 65535 or
      ;; 65280 depending on the display, so a white conversion gives it.
      ;;--------------------------------------------------------------
      (let* ((frame (if (pair? args) (car args) #f))
             (valmax (float (car (color-values "#ffffffffffff" frame)))))
        (mapcar (lambda (x) (/ x valmax))
                (color-values color frame))))

    (define (color-rgb-to-hex red green blue . args)
      ;; GNU Emacs's `color-rgb-to-hex' (`color.el:59').
      ;;--------------------------------------------------------------
      (let ((digits-per-component (if (pair? args) (car args) #f)))
        (unless digits-per-component
          (set! digits-per-component 4))
        (let* ((maxval (if (= digits-per-component 2) 255 65535))
               (fmt (if (= digits-per-component 2)
                        "#%02x%02x%02x"
                        "#%04x%04x%04x")))
          (format fmt (* red maxval) (* green maxval) (* blue maxval)))))

    (define (color-complement color-name)
      ;; GNU Emacs's `color-complement' (`color.el:69').
      ;;--------------------------------------------------------------
      (let ((color (color-name-to-rgb color-name)))
        (list (- 1.0 (nth 0 color))
              (- 1.0 (nth 1 color))
              (- 1.0 (nth 2 color)))))

    (define (color-blend a b . args)
      ;; GNU Emacs's `color-blend' (`color.el:80'): "Blend the two colors
      ;; A and B in linear space with ALPHA."
      ;;--------------------------------------------------------------
      (let ((alpha (if (pair? args) (car args) #f)))
        (unless alpha (set! alpha 0.5))
        (let loop ((i 0) (blend '()))
          (if (< i 3)
              (loop (+ i 1)
                    (cons (+ (* (nth i a) alpha)
                             (* (nth i b) (- 1 alpha)))
                          blend))
              (nreverse blend)))))

    (define (color-gradient start stop step-number)
      ;; GNU Emacs's `color-gradient' (`color.el:96'): "Return a list
      ;; with STEP-NUMBER colors from START to STOP."  It does not include
      ;; the START and STOP colors in the resulting list.
      ;;--------------------------------------------------------------
      (let* ((r (nth 0 start))
             (g (nth 1 start))
             (b (nth 2 start))
             (interval (float (+ 1 step-number)))
             (r-step (/ (- (nth 0 stop) r) interval))
             (g-step (/ (- (nth 1 stop) g) interval))
             (b-step (/ (- (nth 2 stop) b) interval)))
        (let loop ((n 0) (result '()))
          (if (< n step-number)
              (loop (+ n 1)
                    (cons (list (begin (set! r (+ r r-step)) r)
                                (begin (set! g (+ g g-step)) g)
                                (begin (set! b (+ b b-step)) b))
                          result))
              (nreverse result)))))

    (define (color-hue-to-rgb v1 v2 h)
      ;; GNU Emacs's `color-hue-to-rgb' (`color.el:116'): "Compute hue
      ;; from V1 and V2 H. Used internally by `color-hsl-to-rgb'."
      ;;--------------------------------------------------------------
      (cond
       ((< h (/ 6.0)) (+ v1 (* (- v2 v1) h 6.0)))
       ((< h 0.5) v2)
       ((< h (/ 2.0 3)) (+ v1 (* (- v2 v1) (- (/ 2.0 3) h) 6.0)))
       (else v1)))

    (define (color-hsl-to-rgb H S L)
      ;; GNU Emacs's `color-hsl-to-rgb' (`color.el:125'): "Convert hue,
      ;; saturation and luminance to their RGB representation."
      ;;--------------------------------------------------------------
      (if (= S 0.0)
          (list L L L)
          (let* ((m2 (if (<= L 0.5)
                         (* L (+ 1.0 S))
                         (- (+ L S) (* L S))))
                 (m1 (- (* 2.0 L) m2)))
            (list (color-hue-to-rgb m1 m2 (mod (+ H (/ 3.0)) 1))
                  (color-hue-to-rgb m1 m2 H)
                  (color-hue-to-rgb m1 m2 (mod (- H (/ 3.0)) 1))))))

    (define (color-complement-hex color)
      ;; GNU Emacs's `color-complement-hex' (`color.el:141'): "Return the
      ;; color that is the complement of COLOR, in hexadecimal format."
      ;;--------------------------------------------------------------
      (apply color-rgb-to-hex (color-complement color)))

    (define (color-rgb-to-hsv red green blue)
      ;; GNU Emacs's `color-rgb-to-hsv' (`color.el:145'): "Convert RGB
      ;; color components to HSV."
      ;;--------------------------------------------------------------
      (let* ((r (float red))
             (g (float green))
             (b (float blue))
             (max (max r g b))
             (min (min r g b)))
        (if (< (- max min) 1e-8)
            (list 0.0 0.0 min)
            (list (/ (* 2 float-pi
                         (cond ((and (= r g) (= g b)) 0)
                               ((and (= r max) (>= g b))
                                (* 60 (/ (- g b) (- max min))))
                               ((and (= r max) (< g b))
                                (+ 360 (* 60 (/ (- g b) (- max min)))))
                               ((= max g)
                                (+ 120 (* 60 (/ (- b r) (- max min)))))
                               ((= max b)
                                (+ 240 (* 60 (/ (- r g) (- max min)))))))
                     360)
                  (if (= max 0) 0 (- 1 (/ min max)))
                  max))))

    (define (color-rgb-to-hsl red green blue)
      ;; GNU Emacs's `color-rgb-to-hsl' (`color.el:175'): "Convert RGB
      ;; colors to their HSL representation."
      ;;--------------------------------------------------------------
      (let* ((r red)
             (g green)
             (b blue)
             (max (max r g b))
             (min (min r g b))
             (delta (- max min))
             (l (/ (+ max min) 2.0)))
        (if (= delta 0)
            (list 0.0 0.0 l)
            (let* ((s (if (<= l 0.5) (/ delta (+ max min))
                          (/ delta (- 2.0 max min))))
                   (rc (/ (- max r) delta))
                   (gc (/ (- max g) delta))
                   (bc (/ (- max b) delta))
                   (h (mod (/ (cond ((= r max) (- bc gc))
                                    ((= g max) (+ 2.0 rc (- bc)))
                                    (else (+ 4.0 gc (- rc))))
                                6.0)
                           1.0)))
              (list h s l)))))

    (define (color-srgb-to-xyz red green blue)
      ;; GNU Emacs's `color-srgb-to-xyz' (`color.el:204'): "Convert RED
      ;; GREEN BLUE colors from the sRGB color space to CIE XYZ."
      ;;--------------------------------------------------------------
      (let ((r (if (<= red 0.04045)
                   (/ red 12.95)
                   (expt (/ (+ red 0.055) 1.055) 2.4)))
            (g (if (<= green 0.04045)
                   (/ green 12.95)
                   (expt (/ (+ green 0.055) 1.055) 2.4)))
            (b (if (<= blue 0.04045)
                   (/ blue 12.95)
                   (expt (/ (+ blue 0.055) 1.055) 2.4))))
        (list (+ (* 0.4124564 r) (* 0.3575761 g) (* 0.1804375 b))
              (+ (* 0.21266729 r) (* 0.7151522 g) (* 0.0721750 b))
              (+ (* 0.0193339 r) (* 0.1191920 g) (* 0.9503041 b)))))

    (define (color-xyz-to-srgb X Y Z)
      ;; GNU Emacs's `color-xyz-to-srgb' (`color.el:220'): "Convert CIE X Y
      ;; Z colors to sRGB color space."
      ;;--------------------------------------------------------------
      (let ((r (+ (* 3.2404542 X) (* -1.5371385 Y) (* -0.4985314 Z)))
            (g (+ (* -0.9692660 X) (* 1.8760108 Y) (* 0.0415560 Z)))
            (b (+ (* 0.0556434 X) (* -0.2040259 Y) (* 1.0572252 Z))))
        (list (if (<= r 0.0031308)
                  (* 12.92 r)
                  (- (* 1.055 (expt r (/ 2.4))) 0.055))
              (if (<= g 0.0031308)
                  (* 12.92 g)
                  (- (* 1.055 (expt g (/ 2.4))) 0.055))
              (if (<= b 0.0031308)
                  (* 12.92 b)
                  (- (* 1.055 (expt b (/ 2.4))) 0.055)))))

    (define color-d75-xyz '(0.9497 1.0 1.2264))
    (define color-d65-xyz '(0.950455 1.0 1.088753))
    (define color-d55-xyz '(0.9568 1.0 0.9215))
    (define color-d50-xyz '(0.9642 1.0 0.8249))

    (define color-cie-epsilon (/ 216 24389.0))
    (define color-cie-kappa (/ 24389 27.0))

    (define (color-xyz-to-lab X Y Z . args)
      ;; GNU Emacs's `color-xyz-to-lab' (`color.el:250'): "Convert CIE XYZ
      ;; to CIE L*a*b*. WHITE-POINT specifies the (X Y Z) white point for
      ;; the conversion. If omitted or nil, use `color-d65-xyz'."
      ;;--------------------------------------------------------------
      (let ((white-point (if (pair? args) (car args) #f)))
        (let* ((wp (if white-point white-point color-d65-xyz))
               (Xr (nth 0 wp))
               (Yr (nth 1 wp))
               (Zr (nth 2 wp))
               (xr (/ X Xr))
               (yr (/ Y Yr))
               (zr (/ Z Zr))
               (fx (if (> xr color-cie-epsilon)
                       (expt xr (/ 3.0))
                       (/ (+ (* color-cie-kappa xr) 16) 116.0)))
               (fy (if (> yr color-cie-epsilon)
                       (expt yr (/ 3.0))
                       (/ (+ (* color-cie-kappa yr) 16) 116.0)))
               (fz (if (> zr color-cie-epsilon)
                       (expt zr (/ 3.0))
                       (/ (+ (* color-cie-kappa zr) 16) 116.0))))
          (list (- (* 116 fy) 16)
                (* 500 (- fx fy))
                (* 200 (- fy fz))))))

    (define (color-lab-to-xyz L a b . args)
      ;; GNU Emacs's `color-lab-to-xyz' (`color.el:272'): "Convert CIE
      ;; L*a*b* to CIE XYZ."
      ;;--------------------------------------------------------------
      (let ((white-point (if (pair? args) (car args) #f)))
        (let* ((wp (if white-point white-point color-d65-xyz))
               (Xr (nth 0 wp))
               (Yr (nth 1 wp))
               (Zr (nth 2 wp))
               (fy (/ (+ L 16) 116.0))
               (fz (- fy (/ b 200.0)))
               (fx (+ (/ a 500.0) fy))
               (xr (if (> (expt fx 3.0) color-cie-epsilon)
                       (expt fx 3.0)
                       (/ (- (* fx 116) 16) color-cie-kappa)))
               (yr (if (> L (* color-cie-kappa color-cie-epsilon))
                       (expt (/ (+ L 16) 116.0) 3.0)
                       (/ L color-cie-kappa)))
               (zr (if (> (expt fz 3) color-cie-epsilon)
                       (expt fz 3.0)
                       (/ (- (* 116 fz) 16) color-cie-kappa))))
          (list (* xr Xr)
                (* yr Yr)
                (* zr Zr)))))

    (define (color-srgb-to-lab red green blue)
      ;; GNU Emacs's `color-srgb-to-lab' (`color.el:293'): "Convert RGB to
      ;; CIE L*a*b*."
      ;;--------------------------------------------------------------
      (apply color-xyz-to-lab (color-srgb-to-xyz red green blue)))

    (define (color-lab-to-srgb L a b)
      ;; GNU Emacs's `color-lab-to-srgb' (`color.el:297'): "Convert CIE
      ;; L*a*b* to RGB."
      ;;--------------------------------------------------------------
      (apply color-xyz-to-srgb (color-lab-to-xyz L a b)))

    (define (color-xyz-to-xyy X Y Z)
      ;; GNU Emacs's `color-xyz-to-xyy' (`color.el:301'): "Convert CIE XYZ
      ;; to xyY."
      ;;--------------------------------------------------------------
      (let ((d (float (+ X Y Z))))
        (list (/ X d) (/ Y d) Y)))

    (define (color-xyy-to-xyz x y Y)
      ;; GNU Emacs's `color-xyy-to-xyz' (`color.el:306'): "Convert CIE xyY
      ;; to XYZ."
      ;;--------------------------------------------------------------
      (let ((y (float y)))
        (list (/ (* Y x) y) Y (/ (* Y (- 1 x y)) y))))

    (define (color-lab-to-lch L a b)
      ;; GNU Emacs's `color-lab-to-lch' (`color.el:311'): "Convert CIE
      ;; L*a*b* to L*C*h*."
      ;;--------------------------------------------------------------
      (list L (sqrt (+ (* a a) (* b b))) (atan b a)))

    (define (color-lch-to-lab L C h)
      ;; GNU Emacs's `color-lch-to-lab' (`color.el:315'): "Convert CIE
      ;; L*a*b* to L*C*h*."
      ;;--------------------------------------------------------------
      (list L (* C (cos h)) (* C (sin h))))

    (define (color-cie-de2000 color1 color2 . args)
      ;; GNU Emacs's `color-cie-de2000' (`color.el:319'): "Return the
      ;; CIEDE2000 color distance between COLOR1 and COLOR2."
      ;;--------------------------------------------------------------
      (let* ((kL (if (pair? args) (car args) #f))
             (kC (if (and (pair? args) (pair? (cdr args))) (cadr args) #f))
             (kH (if (and (pair? args) (pair? (cdr args))
                          (pair? (cddr args)))
                     (caddr args)
                     #f))
             (kL (or kL 1))
             (kC (or kC 1))
             (kH (or kH 1))
             (L1 (nth 0 color1))
             (a1 (nth 1 color1))
             (b1 (nth 2 color1))
             (L2 (nth 0 color2))
             (a2 (nth 1 color2))
             (b2 (nth 2 color2))
             (C1 (sqrt (+ (expt a1 2.0) (expt b1 2.0))))
             (C2 (sqrt (+ (expt a2 2.0) (expt b2 2.0))))
             (Cbar (/ (+ C1 C2) 2.0))
             (G (* 0.5 (- 1 (sqrt (/ (expt Cbar 7.0)
                                      (+ (expt Cbar 7.0) (expt 25 7.0)))))))
             (a1-prime (* (+ 1 G) a1))
             (a2-prime (* (+ 1 G) a2))
             (C1-prime (sqrt (+ (expt a1-prime 2.0) (expt b1 2.0))))
             (C2-prime (sqrt (+ (expt a2-prime 2.0) (expt b2 2.0))))
             (h1-prime (if (and (= b1 0) (= a1-prime 0))
                           0
                           (let ((v (atan b1 a1-prime)))
                             (if (< v 0)
                                 (+ v (* 2 float-pi))
                                 v))))
             (h2-prime (if (and (= b2 0) (= a2-prime 0))
                           0
                           (let ((v (atan b2 a2-prime)))
                             (if (< v 0)
                                 (+ v (* 2 float-pi))
                                 v))))
             (delta-L-prime (- L2 L1))
             (delta-C-prime (- C2-prime C1-prime))
             (delta-h-prime (cond ((= (* C1-prime C2-prime) 0) 0)
                                  ((<= (abs (- h2-prime h1-prime)) float-pi)
                                   (- h2-prime h1-prime))
                                  ((> (- h2-prime h1-prime) float-pi)
                                   (- (- h2-prime h1-prime) (* 2 float-pi)))
                                  ((< (- h2-prime h1-prime) (- float-pi))
                                   (+ (- h2-prime h1-prime) (* 2 float-pi)))
                                  (else 0)))
             (delta-H-prime (* 2 (sqrt (* C1-prime C2-prime))
                               (sin (/ delta-h-prime 2.0))))
             (Lbar-prime (/ (+ L1 L2) 2.0))
             (Cbar-prime (/ (+ C1-prime C2-prime) 2.0))
             (hbar-prime (cond ((= (* C1-prime C2-prime) 0)
                                (+ h1-prime h2-prime))
                               ((<= (abs (- h1-prime h2-prime)) float-pi)
                                (/ (+ h1-prime h2-prime) 2.0))
                               ((< (+ h1-prime h2-prime) (* 2 float-pi))
                                (/ (+ h1-prime h2-prime (* 2 float-pi)) 2.0))
                               ((>= (+ h1-prime h2-prime) (* 2 float-pi))
                                (/ (+ h1-prime h2-prime (* -2 float-pi)) 2.0))
                               (else 0)))
             (T (+ 1
                   (- (* 0.17 (cos (- hbar-prime (degrees-to-radians 30)))))
                   (* 0.24 (cos (* hbar-prime 2)))
                   (* 0.32 (cos (+ (* hbar-prime 3) (degrees-to-radians 6))))
                   (- (* 0.20 (cos (- (* hbar-prime 4)
                                      (degrees-to-radians 63)))))))
             (delta-theta (* (degrees-to-radians 30)
                             (exp (- (expt (/ (- hbar-prime
                                                (degrees-to-radians 275))
                                             (degrees-to-radians 25))
                                           2.0)))))
             (Rc (* 2 (sqrt (/ (expt Cbar-prime 7.0)
                               (+ (expt Cbar-prime 7.0) (expt 25.0 7.0))))))
             (Sl (+ 1 (/ (* 0.015 (expt (- Lbar-prime 50) 2.0))
                         (sqrt (+ 20 (expt (- Lbar-prime 50) 2.0))))))
             (Sc (+ 1 (* Cbar-prime 0.045)))
             (Sh (+ 1 (* 0.015 Cbar-prime T)))
             (Rt (- (* (sin (* delta-theta 2)) Rc))))
        (sqrt (+ (expt (/ delta-L-prime (* Sl kL)) 2.0)
                 (expt (/ delta-C-prime (* Sc kC)) 2.0)
                 (expt (/ delta-H-prime (* Sh kH)) 2.0)
                 (* Rt (/ delta-C-prime (* Sc kC))
                    (/ delta-H-prime (* Sh kH)))))))

    (define (color-oklab-to-xyz l a b)
      ;; GNU Emacs's `color-oklab-to-xyz' (`color.el:390'): "Convert the
      ;; OkLab color represented by L A B to CIE XYZ."
      ;;--------------------------------------------------------------
      (let ((ll (expt (+ (* 1.0 l) (* 0.39633779 a) (* 0.21580376 b)) 3))
            (mm (expt (+ (* 1.00000001 l) (* -0.10556134 a)
                         (* -0.06385417 b)) 3))
            (ss (expt (+ (* 1.00000005 l) (* -0.08948418 a)
                         (* -1.29148554 b)) 3)))
        (list (+ (* ll 1.22701385) (* mm -0.55779998) (* ss 0.28125615))
              (+ (* ll -0.04058018) (* mm 1.11225687) (* ss -0.07167668))
              (+ (* ll -0.07638128) (* mm -0.42148198) (* ss 1.58616322)))))

    (define (color-xyz-to-oklab x y z)
      ;; GNU Emacs's `color-xyz-to-oklab' (`color.el:403'): "Convert the
      ;; CIE XYZ color represented by X Y Z to Oklab."
      ;;--------------------------------------------------------------
      (let ((ll (+ (* x 0.8189330101) (* y 0.3618667424)
                   (* z -0.1288597137)))
            (mm (+ (* x 0.0329845436) (* y 0.9293118715)
                   (* z 0.0361456387)))
            (ss (+ (* x 0.0482003018) (* y 0.2643662691)
                   (* z 0.6338517070))))
        (let* ((cube-root (lambda (f)
                            (if (< f 0)
                                (- (expt (- f) (/ 1.0 3.0)))
                                (expt f (/ 1.0 3.0)))))
               (lll (cube-root ll))
               (mmm (cube-root mm))
               (sss (cube-root ss)))
          (list (+ (* lll 0.2104542553) (* mmm 0.7936177850)
                   (* sss -0.0040720468))
                (+ (* lll 1.9779984951) (* mmm -2.4285922050)
                   (* sss 0.4505937099))
                (+ (* lll 0.0259040371) (* mmm 0.7827717662)
                   (* sss -0.8086757660))))))

    (define (color-oklab-to-srgb l a b)
      ;; GNU Emacs's `color-oklab-to-srgb' (`color.el:420').
      ;;--------------------------------------------------------------
      (apply color-xyz-to-srgb (color-oklab-to-xyz l a b)))

    (define (color-srgb-to-oklab r g b)
      ;; GNU Emacs's `color-srgb-to-oklab' (`color.el:424').
      ;;--------------------------------------------------------------
      (apply color-xyz-to-oklab (color-srgb-to-xyz r g b)))

    (define (color-clamp value)
      ;; GNU Emacs's `color-clamp' (`color.el:428'): "Make sure VALUE is a
      ;; number between 0.0 and 1.0 inclusive."
      ;;--------------------------------------------------------------
      (min 1.0 (max 0.0 value)))

    (define (color-saturate-hsl H S L percent)
      ;; GNU Emacs's `color-saturate-hsl' (`color.el:432').
      ;;--------------------------------------------------------------
      (list H (color-clamp (+ S (/ percent 100.0))) L))

    (define (color-saturate-name name percent)
      ;; GNU Emacs's `color-saturate-name' (`color.el:439').
      ;;--------------------------------------------------------------
      (apply color-rgb-to-hex
             (apply color-hsl-to-rgb
                    (apply color-saturate-hsl
                           (append (apply color-rgb-to-hsl
                                          (color-name-to-rgb name))
                                   (list percent))))))

    (define (color-desaturate-hsl H S L percent)
      ;; GNU Emacs's `color-desaturate-hsl' (`color.el:450').
      ;;--------------------------------------------------------------
      (color-saturate-hsl H S L (- percent)))

    (define (color-desaturate-name name percent)
      ;; GNU Emacs's `color-desaturate-name' (`color.el:457').
      ;;--------------------------------------------------------------
      (color-saturate-name name (- percent)))

    (define (color-lighten-hsl H S L percent)
      ;; GNU Emacs's `color-lighten-hsl' (`color.el:462').
      ;;--------------------------------------------------------------
      (let ((p (/ percent 100.0)))
        (if (> p 0.0)
            (set! L (* L (- 1.0 p)))
            (set! p (- (* L (abs p)))))
        (list H S (color-clamp (+ L p)))))

    (define (color-lighten-name name percent)
      ;; GNU Emacs's `color-lighten-name' (`color.el:473').
      ;;--------------------------------------------------------------
      (apply color-rgb-to-hex
             (apply color-hsl-to-rgb
                    (apply color-lighten-hsl
                           (append (apply color-rgb-to-hsl
                                          (color-name-to-rgb name))
                                   (list percent))))))

    (define (color-darken-hsl H S L percent)
      ;; GNU Emacs's `color-darken-hsl' (`color.el:484').
      ;;--------------------------------------------------------------
      (color-lighten-hsl H S L (- percent)))

    (define (color-darken-name name percent)
      ;; GNU Emacs's `color-darken-name' (`color.el:491').
      ;;--------------------------------------------------------------
      (color-lighten-name name (- percent)))

    ))
