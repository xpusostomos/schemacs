;; Tests for `(schemacs eshell esh-util)'.  Expectations were measured on
;; Emacs 31.1 where the function exists there (GITE's 32 source has the
;; task-list additions, noted at their rows); the range and pseudo-string
;; rows use Emacs's text-property conventions.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) string-contains)
        (only (schemacs subr) string-prefix-p)
        (only (schemacs eshell esh-util)
              eshell-convert eshell-convert-args eshell-stringify
              eshell-stringify-list eshell-list-to-string
              eshell-flatten-and-stringify eshell-to-flat-string
              eshell-split-filename eshell-split-path
              eshell-get-path eshell-set-path
              eshell-printable-size eshell-winnow-list
              eshell-find-delimiter eshell-substring
              eshell-convertible-to-number-p eshell-mark-numeric-string
              eshell--numeric-string-p eshell--do-mark-numeric-string
              eshell-range eshell-range-p eshell-range-begin eshell-range-end
              eshell-range-create eshell--range-string-p
              eshell--string-to-range
              eshell--region-p
              eshell-task-list-p eshell-make-task-list eshell-processp
              eshell-condition-case eshell-debug-command
              eshell-always-debug-command eshell-debug-command-start
              eshell-with-temp-command eshell-with-private-file-modes
              eshell-make-private-directory
              eshell-copy-environment eshell-subgroups
              eshell-read-passwd-file eshell-group-id eshell-group-name
              eshell-user-id *eshell-stringify-t*
              *eshell-debug-command* *eshell-handle-errors*
              eshell-debug-command-buffer
              eshell-command-output-properties eshell--mark-as-output
              eshell--unmark-string-as-output)
        (only (schemacs subr) with-temp-buffer)
        (only (schemacs buffer) get-buffer-create with-current-buffer
              erase-buffer current-buffer)
        (only (schemacs editfns) insert point point-min point-max goto-char
              buffer-string buffer-substring)
        (only (schemacs textprop) put-text-property get-text-property)
        (only (schemacs fileio) expand-file-name)
        (only (schemacs files) make-temp-file delete-file))

(test-begin "schemacs_eshell_esh_util")

;;------------------------------------------------------------------
;; conversion and stringify
;;------------------------------------------------------------------

(test-equal "eshell-convert splits and marks numeric lines"
  (list 2 #t #t)
  (let ((res (eshell-convert "1\n2\n")))
    (list (length res)
          (eshell--numeric-string-p (car res))
          (eshell--numeric-string-p (cadr res)))))

(test-equal "eshell-convert keeps non-numeric lines plain"
  '("a" "b")
  (eshell-convert "a\nb\n"))

(test-equal "eshell-convert to-string strips trailing newlines"
  "1\n2"
  (eshell-convert "1\n2\n" #t))

(test-equal "eshell-convert marks a single numeric string"
  (list "42" #t)
  (let ((s (eshell-convert "42")))
    (list s (eshell--numeric-string-p s))))

(test-equal "eshell-convertible-to-number-p covers integers, decimals and exponents"
  '(0 0 0 0 0 #f #f)
  (map eshell-convertible-to-number-p
       '("42" "-3" "1.5" ".5" "2e3" "abc" "1x")))

(test-equal "eshell-stringify answers Emacs's forms"
  (list "(a b)" "t" #f "42" "42")
  (list (eshell-stringify '(a b))
        (eshell-stringify #t)
        (parameterize ((*eshell-stringify-t* #f)) (eshell-stringify #t))
        (let ((s (eshell-stringify 42))) s)
        (eshell-stringify 42 #t)))

(test-equal "eshell-stringify t is t by default"
  "t"
  (eshell-stringify #t))

(test-equal "eshell-stringify of a number without quoting is marked numeric"
  (list #t 2)
  (let ((s (eshell-stringify 42)))
    (list (eshell--numeric-string-p s) (string-length s))))

(test-equal "eshell-list-to-string joins values by a space"
  "a 2"
  (eshell-list-to-string '("a" 2)))

(test-equal "eshell-stringify-list respects QUOTED"
  '(("1") "1")
  (list (eshell-stringify-list '(1) #t)
        (let ((s (car (eshell-stringify-list '(1)))))
          (if (eshell--numeric-string-p s) "1" #f))))

(test-equal "eshell-flatten-and-stringify flattens nested lists"
  "a b c"
  (eshell-flatten-and-stringify '("a" (("b") "c"))))

(test-equal "eshell-to-flat-string replaces newlines with spaces"
  "a b"
  (eshell-to-flat-string "a\nb\n"))

;;------------------------------------------------------------------
;; filenames and PATH
;;------------------------------------------------------------------

(test-equal "eshell-split-filename splits absolute and trailing-slash names"
  '(("/" "a/" "b/" "c.txt") ("a/"))
  (list (eshell-split-filename "/a/b/c.txt")
        (eshell-split-filename "a/")))

(test-equal "eshell-split-path is the obsolete alias of eshell-split-filename"
  (list "a/" "b.txt")
  (eshell-split-path "a/b.txt"))

(test-equal "eshell-get-path and eshell-set-path round-trip a list"
  '("/a" "/b")
  (with-temp-buffer
    (eshell-set-path "/a:/b")
    (eshell-get-path #t)))

(test-equal "eshell-get-path preserves an already-list path"
  '("/x" "/y")
  (with-temp-buffer
    (eshell-set-path '("/x" "/y"))
    (eshell-get-path #t)))

;;------------------------------------------------------------------
;; size and filtering
;;------------------------------------------------------------------

(test-equal "eshell-printable-size formats plain, binary and decimal sizes"
  '("1234567" "1.2M" "1.2M" "10")
  (list (eshell-printable-size 1234567)
        (eshell-printable-size 1234567 1024)
        (eshell-printable-size 1234567 1000)
        (eshell-printable-size 1000 #f 100)))

(test-equal "eshell-printable-size rejects a bad human-readable base"
  'error
  (guard (e (else 'error))
    (eshell-printable-size 1 100)))

(test-equal "eshell-printable-size adds faces when colors are requested"
  (list 'bold-italic 'bold #f)
  (let ((big (eshell-printable-size 2000000000 1000 #f #t))
        (mid (eshell-printable-size 2000000 1000 #f #t))
        (small (eshell-printable-size 10 1000 #f #t)))
    (list (get-text-property 0 'face big)
          (get-text-property 0 'face mid)
          (get-text-property 0 'face small))))

(test-equal "eshell-winnow-list filters by exclude regexp and predicates"
  '(("def" "ax") ("abc" "ax") "abc")
  (list (eshell-winnow-list '("abc" "def" "ax") "b")
        (eshell-winnow-list '("abc" "def" "ax") #f
                            (list (lambda (x) (string-prefix-p "a" x))))
        (eshell-winnow-list "abc" #f)))

(test-equal "eshell-substring cuts and preserves short strings"
  (list "abc" "abc" #f)
  (list (eshell-substring "abcdef" 3)
        (eshell-substring "abc" 5)
        (eshell-substring #f 3)))

;;------------------------------------------------------------------
;; delimiters and ranges
;;------------------------------------------------------------------

(test-equal "eshell-find-delimiter finds a matching close forward and nil reverse"
  '(9 #f 6)
  (list (with-temp-buffer
          (insert "(a (b) c)")
          (goto-char 1)
          (eshell-find-delimiter #\( #\)))
        (with-temp-buffer
          (insert "(a (b) c)")
          (goto-char 10)
          (eshell-find-delimiter #\( #\) #f #t))
        (with-temp-buffer
          (insert "\"a\\\"b\"")
          (goto-char 1)
          (eshell-find-delimiter #\" #\" #f #f #t))))

(test-equal "eshell--region-p recognises number/marker pairs"
  '(#t #f #f)
  (list (eshell--region-p (cons 1 2))
        (eshell--region-p #f)
        (eshell--region-p '(1 . a))))

(test-equal "range strings decode begin and end"
  '(#t 12 34)
  (let ((s (string-copy "12-34")))
    (put-text-property 0 2 'number #t s)
    (put-text-property 3 5 'number #t s)
    (put-text-property 2 3 'eshell-range #t s)
    (let ((r (eshell--string-to-range s)))
      (list (if (eshell--range-string-p s) #t #f)
            (eshell-range-begin r)
            (eshell-range-end r)))))

(test-equal "eshell-range accessors and predicate"
  (list #t 1 5)
  (let ((r (eshell-range-create 1 5)))
    (list (eshell-range-p r) (eshell-range-begin r) (eshell-range-end r))))

;;------------------------------------------------------------------
;; condition, debug, temporary command
;;------------------------------------------------------------------

(test-equal "eshell-condition-case returns form or catches error per eshell-handle-errors"
  '(42 caught 99)
  (list (parameterize ((*eshell-handle-errors* #t))
          (eshell-condition-case err 42 (error 'caught)))
        (parameterize ((*eshell-handle-errors* #t))
          (eshell-condition-case err (error "boom") (error 'caught)))
        (parameterize ((*eshell-handle-errors* #f))
          (eshell-condition-case err 99 (error 'caught)))))

(test-equal "eshell-debug-command writes only when its kind is enabled"
  (list 10 1 #t)
  (parameterize ((*eshell-debug-command* '(form)))
    (with-current-buffer (get-buffer-create eshell-debug-command-buffer)
      (erase-buffer))
    (eshell-debug-command 'form "hi %s" "there")
    (let ((enabled (with-current-buffer
                       (get-buffer-create eshell-debug-command-buffer)
                     (buffer-string))))
      (with-current-buffer (get-buffer-create eshell-debug-command-buffer)
        (erase-buffer))
      (eshell-debug-command 'process "nope %s" "x")
      (let ((disabled (with-current-buffer
                          (get-buffer-create eshell-debug-command-buffer)
                        (buffer-string))))
        (list (and (string? enabled) (string-contains enabled "hi there"))
              (string-contains enabled "\f")
              (string=? disabled ""))))))

(test-equal "eshell-with-temp-command inserts, narrows and removes the text"
  '((("abc" 1 4) ""))
  (list
   (with-temp-buffer
     (let ((seen #f))
       (eshell-with-temp-command "abc"
         (set! seen (list (buffer-string) (point-min) (point-max))))
       (list seen (buffer-string))))))

(test-equal "eshell-with-temp-command takes a region"
  "bc"
  (with-temp-buffer
    (insert "abcd")
    (eshell-with-temp-command (cons 2 4)
      (buffer-substring (point-min) (point-max)))))

;;------------------------------------------------------------------
;; misc
;;------------------------------------------------------------------

(test-equal "eshell-task-list-p accepts a list of tasks and non-tasks fail"
  '(#t #f)
  (list (eshell-task-list-p '())
        (eshell-task-list-p '(not-a-task))))

(test-equal "eshell-make-task-list wraps one task and accepts a list"
  (list '() #f)
  (list (eshell-make-task-list '())
        (eshell-make-task-list 42)))

(test-equal "eshell-processp answers nil for a non-process"
  #f
  (eshell-processp 42))

(test-equal "eshell-copy-environment copies each entry into a fresh string"
  #t
  (let ((env (eshell-copy-environment)))
    (let loop ((e env))
      (cond ((null? e) #t)
            ((string? (car e)) (loop (cdr e)))
            (else #f)))))

(test-equal "eshell-read-passwd-file reads a passwd-style file"
  '((1000 . "alice") (65534 . "nobody") (0 . "root"))
  (let ((file (make-temp-file "eshell-passwd-test")))
    (dynamic-wind
      (lambda () #f)
      (lambda ()
        (call-with-output-file file
          (lambda (p)
            (display "root:x:0:0:root:/root:/bin/sh\n" p)
            (display "nobody:x:65534:65534:nobody:/:/sbin/nologin\n" p)
            (display "alice:x:1000:1000:Alice:/home/alice:/bin/sh\n" p)))
        (eshell-read-passwd-file file))
      (lambda () (delete-file file)))))

(test-equal "eshell-subgroups answers nil for a group with no subgroups"
  '()
  (eshell-subgroups 'eshell-util))

(test-end "schemacs_eshell_esh_util")
