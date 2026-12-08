;; `uniquify.el''s naming algorithm and the two hooks that reach it.
;;
;; Every expectation in the naming table was measured on Emacs 31.1 in
;; `emacs -Q --batch` with `(require 'uniquify)` and then reproduced
;; here: the same buffers, the same dirnames and the same call.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) mkdir)
        (only (schemacs buffer)
              get-buffer-create buffer-name with-current-buffer
              set!buffer-file-name set!major-mode set-buffer-local-value!
              rename-buffer)
        (only (schemacs files)
              create-file-buffer find-file-noselect kill-buffer)
        (only (schemacs editfns) buffer-string)
        (only (schemacs fns) substring-no-properties)
        (only (schemacs textprop) get-text-property)
        (only (schemacs uniquify)
              uniquify-rationalize-file-buffer-names uniquify-managed
              uniquify-get-unique-names uniquify-buffer-file-name
              uniquify-min-dir-content uniquify-buffer-name-style))

(test-begin "schemacs_uniquify")

(define (visiting name file)
  ;; A buffer with BUFFER-FILE-NAME set, as `find-file-noselect` leaves
  ;; one after the text is read.
  (let ((b (get-buffer-create name)))
    (with-current-buffer b (set!buffer-file-name b file))
    b))

(define (kill! b)
  (kill-buffer b))

;;------------------------------------------------------------------
;; The naming table - Emacs 31.1's answers
;;------------------------------------------------------------------

;; files with different base names keep their names
(let ((b1 (visiting "x.txt" "/tmp/uq/a/x.txt"))
      (b2 (visiting "y.txt" "/tmp/uq/b/y.txt")))
  (uniquify-rationalize-file-buffer-names "x.txt" "/tmp/uq/a" b1)
  (uniquify-rationalize-file-buffer-names "y.txt" "/tmp/uq/b" b2)
  (test-equal "independent names" '("x.txt" "y.txt")
              (list (buffer-name b1) (buffer-name b2)))
  (kill! b1) (kill! b2))

;; a conflict takes path components in post-forward-angle-brackets
(let ((b1 (visiting "z.txt" "/tmp/uq/a/z.txt"))
      (b2 (visiting "z.txt<2>" "/tmp/uq/b/z.txt")))
  (uniquify-rationalize-file-buffer-names "z.txt" "/tmp/uq/a" b1)
  (uniquify-rationalize-file-buffer-names "z.txt" "/tmp/uq/b" b2)
  (test-equal "conflict is uniquified" '("z.txt<a>" "z.txt<b>")
              (list (buffer-name b1) (buffer-name b2)))
  (kill! b1) (kill! b2))

;; two Dired buffers on the same directory, whose directory comes from
;; `list-buffers-directory'
(let ((b1 (get-buffer-create "d1"))
      (b2 (get-buffer-create "d2")))
  (with-current-buffer b1
    (set!major-mode 'dired-mode b1)
    (set-buffer-local-value! b1 'list-buffers-directory "/tmp/uq/a/"))
  (with-current-buffer b2
    (set!major-mode 'dired-mode b2)
    (set-buffer-local-value! b2 'list-buffers-directory "/tmp/uq/a/"))
  (uniquify-rationalize-file-buffer-names "a" "/tmp/uq/a" b1)
  (uniquify-rationalize-file-buffer-names "a" "/tmp/uq/a" b2)
  (test-equal "dired buffers" '("a<uq>" "a<a>")
              (list (buffer-name b1) (buffer-name b2)))
  (kill! b1) (kill! b2))

;; `uniquify-min-dir-content' pulls that many components
(let ((b1 (visiting "u1" "/tmp/uq/a/w.txt"))
      (b2 (visiting "u2" "/tmp/uq/b/w.txt")))
  (parameterize ((uniquify-min-dir-content 2))
    (uniquify-rationalize-file-buffer-names "w.txt" "/tmp/uq/a" b1)
    (uniquify-rationalize-file-buffer-names "w.txt" "/tmp/uq/b" b2))
  (test-equal "min-dir-content" '("w.txt<uq/a>" "w.txt<uq/b>")
              (list (buffer-name b1) (buffer-name b2)))
  (kill! b1) (kill! b2))

;;------------------------------------------------------------------
;; create-file-buffer, and its advice
;;------------------------------------------------------------------

(let ((b1 (create-file-buffer "/tmp/uq/c1/q.txt"))
      (b2 (create-file-buffer "/tmp/uq/c2/q.txt")))
  (test-equal "create-file-buffer names" '("q.txt" "q.txt<c2>")
              (list (buffer-name b1) (buffer-name b2)))
  (test-equal "the first is not managed, the second is"
              '(#f #t)
              (list (if (uniquify-managed b1) #t #f)
                    (if (uniquify-managed b2) #t #f)))
  (kill! b1) (kill! b2))

;;------------------------------------------------------------------
;; find-file-noselect visits two same-named files into two buffers
;;------------------------------------------------------------------

(define uq-root "/tmp/schemacs-uniquify-test")
(guard (e (#t #f)) (mkdir uq-root))
(guard (e (#t #f)) (mkdir (string-append uq-root "/a")))
(guard (e (#t #f)) (mkdir (string-append uq-root "/b")))
(call-with-output-file (string-append uq-root "/a/same.txt")
  (lambda (p) (display "aaa\n" p)))
(call-with-output-file (string-append uq-root "/b/same.txt")
  (lambda (p) (display "bbb\n" p)))

(let ((b1 (find-file-noselect (string-append uq-root "/a/same.txt")))
      (b2 (find-file-noselect (string-append uq-root "/b/same.txt"))))
  (test-equal "visiting two same-named files" '("same.txt<a>" "same.txt<b>")
              (list (buffer-name b1) (buffer-name b2)))
  (test-equal "each holds its own file" '("aaa\n" "bbb\n")
              (list (with-current-buffer b1 (buffer-string))
                    (with-current-buffer b2 (buffer-string))))
  (test-equal "both are managed" '(#t #t)
              (list (if (uniquify-managed b1) #t #f)
                    (if (uniquify-managed b2) #t #f)))
  (kill! b1) (kill! b2))

;;------------------------------------------------------------------
;; uniquify-get-unique-names
;;------------------------------------------------------------------

(let ((b1 (visiting "m1" "/tmp/uq/a/m.txt"))
      (b2 (visiting "m2" "/tmp/uq/b/m.txt")))
  (uniquify-rationalize-file-buffer-names "m.txt" "/tmp/uq/a" b1)
  (uniquify-rationalize-file-buffer-names "m.txt" "/tmp/uq/b" b2)
  (let ((names (uniquify-get-unique-names (list b1 b2))))
    (test-equal "unique names" '("m.txt<a>" "m.txt<b>")
                (map substring-no-properties names))
    (test-assert "the first name points at the first buffer"
                 (eq? b1 (get-text-property 0 'uniquify-orig-buffer
                                            (car names))))
    (test-assert "the second name points at the second buffer"
                 (eq? b2 (get-text-property 0 'uniquify-orig-buffer
                                            (cadr names)))))
  (kill! b1) (kill! b2))

;;------------------------------------------------------------------
;; rename-buffer and kill-buffer run their uniquify hooks
;;------------------------------------------------------------------

;; a unique rename rerationalizes rather than being uniquified
(let ((b (visiting "r.txt" "/tmp/uq/a/r.txt")))
  (uniquify-rationalize-file-buffer-names "r.txt" "/tmp/uq/a" b)
  (with-current-buffer b (rename-buffer "newname.txt" #t))
  (test-equal "rename through the advice" "newname.txt" (buffer-name b))
  (kill! b))

;; killing one of two conflicted buffers returns the other to the plain
;; name
(let ((b1 (visiting "k1" "/tmp/uq/a/k.txt"))
      (b2 (visiting "k2" "/tmp/uq/b/k.txt")))
  (uniquify-rationalize-file-buffer-names "k.txt" "/tmp/uq/a" b1)
  (uniquify-rationalize-file-buffer-names "k.txt" "/tmp/uq/b" b2)
  (test-equal "conflicted before the kill" '("k.txt<a>" "k.txt<b>")
              (list (buffer-name b1) (buffer-name b2)))
  (kill! b1)
  (test-equal "rerationalized after the kill" '("k.txt" #t)
              (list (buffer-name b2)
                    (if (uniquify-managed b2) #t #f)))
  (kill! b2))

;; the default style is Emacs's
(test-equal "default style" 'post-forward-angle-brackets
            (uniquify-buffer-name-style))

(test-end "schemacs_uniquify")
