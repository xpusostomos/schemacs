(define-library (schemacs net tramp-uu)
  ;; GNU Emacs's `lisp/net/tramp-uu.el' in the file's order: uuencode
  ;; in Lisp on top of `base64-encode-region'.
  ;;
  ;; Named gap: the `tramp-unload-hook' entry that calls `unload-feature'
  ;; is not carried (this tree has no unload machinery).
  ;;--------------------------------------------------------------

  (import
    (scheme base)
    (only (guile) while)
    (only (schemacs editfns)
          base64-encode-region point point-min point-max goto-char insert
          char-after save-excursion delete-region)
    (only (schemacs cmds) beginning-of-line delete-char)
    (only (schemacs character) char-to-string)
    (only (schemacs net tramp-compat) tramp-unload-hook)
    (only (schemacs subr) add-hook))

  (export tramp-uu-b64-alphabet tramp-uu-b64-char-to-byte-alist
          tramp-uu-byte-to-uu-char tramp-uu-b64-char-to-byte
          tramp-uuencode-region)

  (begin

    (define tramp-uu-b64-alphabet
      "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
      ;; ^ "Mapping from base64-encoded character to the byte it represents."
      )

    (define tramp-uu-b64-char-to-byte-alist
      ;; `tramp-uu.el:36': the alist of (character . byte).
      (let loop ((i 0) (chars (string->list tramp-uu-b64-alphabet)) (acc '()))
        (if (null? chars)
            (reverse acc)
            (loop (+ i 1) (cdr chars)
                  (cons (cons (car chars) i) acc)))))

    (define (tramp-uu-byte-to-uu-char byte)
      "Return the character encoding BYTE."
      ;; `tramp-uu.el:45': ?` for zero, otherwise byte + 32.
      (if (= byte 0) #\` (integer->char (+ byte 32))))

    (define (tramp-uu-b64-char-to-byte char)
      "Return the byte that is encoded as CHAR."
      ;; `tramp-uu.el:49'.
      (cdr (assq char tramp-uu-b64-char-to-byte-alist)))

    (define (tramp-uuencode-region beg end)
      "UU-encode the region between BEG and END."
      ;; `tramp-uu.el:54'.
      ;; First we base64 encode the region, then we transmogrify that
      ;; into uu encoding.
      (let ((len (base64-encode-region beg end #t))
            (i 0))
        (save-excursion
          (goto-char beg)
          (set! i 0)
          (while (< i len)
            (let ((c (char-after (point))))
              (delete-char 1)
              (if (char=? c #\=)
                  ;; "=" means padding.  Insert "`" instead.  Not counted
                  ;; for length.
                  (begin
                    (insert "`")
                    (set! len (- len 1)))
                  (begin
                    (insert (tramp-uu-byte-to-uu-char
                             (tramp-uu-b64-char-to-byte c)))
                    (set! i (+ i 1)))))
            ;; Every 60 characters, add "M" at beginning of line (as
            ;; length byte) and insert a newline.
            (when (= 0 (modulo i 60))
              (save-excursion
                (beginning-of-line)
                (insert (char-to-string (+ 32 (quotient (* 3 60) 4)))))
              (insert "\n")))
          ;; If there is something leftover, we compute the length byte
          ;; for that stuff and insert it and a trailing newline.
          (unless (= 0 (modulo i 60))
            (save-excursion
              (beginning-of-line)
              (insert (char-to-string
                       (+ 32 (modulo (- end beg) 45)))))
            (insert "\n"))
          ;; Why is there always a "`" line at the end?
          (insert "`\nend\n")
          (goto-char beg)
          (insert "begin 600 xxx\n"))))

    ;; The `tramp-unload-hook' entry that calls `unload-feature' is not
    ;; carried.
    ))
