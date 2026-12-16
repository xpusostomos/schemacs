(define-library (schemacs url url-util)
  ;; GNU Emacs's `lisp/url/url-util.el' - the percent-decoding half
  ;; ansi-osc and url-parse need.
  ;;
  ;; Named departures: a partial port (only `url-unhex' and
  ;; `url-unhex-string' are carried; the rest of url-util.el is named
  ;; as not carried).  There are no unibyte strings in this tree, so
  ;; the percent-decoded bytes are decoded as UTF-8 through
  ;; `decode-coding-string' and code points that cannot be a Scheme
  ;; character (eight-bit bytes) become U+FFFD through
  ;; `code-point->char'.  Emacs's unibyte result is later decoded by
  ;; the filesystem layer; doing it here is the same end result for a
  ;; file name.

  (import (scheme base)
          (scheme char)
          (only (guile) u32vector->list)
          (only (schemacs coding) decode-coding-string)
          (only (schemacs buffer-text) code-point->char))

  (export url-unhex url-unhex-string)

  (begin

    (define (url-unhex x)
      ;; GNU Emacs's `url-unhex' (`url-util.el:248').  X is a character
      ;; here; Emacs's integer character is converted by the caller.
      (if (char>? x #\9)
          (if (char>=? x #\a)
              (+ 10 (- (char->integer x) (char->integer #\a)))
              (+ 10 (- (char->integer x) (char->integer #\A))))
          (- (char->integer x) (char->integer #\0))))

    (define (%hex-char? c)
      (or (char-numeric? c)
          (and (char>=? c #\a) (char<=? c #\f))
          (and (char>=? c #\A) (char<=? c #\F))))

    (define (%hex-at s j len)
      (and (< (+ j 2) len)
           (char=? (string-ref s j) #\%)
           (%hex-char? (string-ref s (+ j 1)))
           (%hex-char? (string-ref s (+ j 2)))
           (let ((ch1 (url-unhex (string-ref s (+ j 1))))
                 (ch2 (url-unhex (string-ref s (+ j 2)))))
             (+ (* 16 ch1) ch2))))

    (define (%decode-utf8-bytes bytes)
      (let ((decoded (decode-coding-string (apply bytevector bytes) 'utf-8)))
        (list->string (map code-point->char (u32vector->list decoded)))))

    (define (url-unhex-string str . args)
      ;; GNU Emacs's `url-unhex-string' (`url-util.el:274'): "Decode %XX
      ;; sequences in a percent-encoded URL."
      ;;--------------------------------------------------------------
      (let ((allow-newlines (and (pair? args) (car args)))
            (s (if (or (not str) (null? str)) "" str)))
        (let ((len (string-length s)))
          (let loop ((i 0) (out '()))
            (if (>= i len)
                (list->string (reverse out))
                (let ((code (%hex-at s i len)))
                  (cond
                   ((not code)
                    (loop (+ i 1) (cons (string-ref s i) out)))
                   ((and (not allow-newlines)
                         (or (= code 10) (= code 13)))
                    (loop (+ i 3) (cons #\space out)))
                   ((>= code 128)
                    (let gather ((j (+ i 3)) (bytes (list code)))
                      (let ((next (%hex-at s j len)))
                        (if (and next (>= next 128))
                            (gather (+ j 3) (cons next bytes))
                            (let ((decoded (%decode-utf8-bytes
                                            (reverse bytes))))
                              (loop j (append (reverse (string->list decoded))
                                              out)))))))
                   (else
                    (loop (+ i 3) (cons (integer->char code) out))))))))))

    ))
