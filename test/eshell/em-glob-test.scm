;; Tests for `(schemacs eshell em-glob)': GNU Emacs's `lisp/eshell/em-glob.el'.
;; Expectations marked Emacs were measured on installed GNU Emacs 31.1
;; (`emacs -Q --batch`).

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) mkdir open-output-file close-port)
        (only (schemacs subr) with-temp-buffer error-message-string
              number-sequence)
        (only (schemacs buffer) current-buffer set!buffer-default-directory
              hook-value)
        (only (schemacs editfns) insert point goto-char)
        (only (schemacs textprop) get-text-property)
        (only (schemacs files) make-temp-file)
        (only (schemacs eshell esh-arg)
              eshell-parse-argument-hook eshell-special-chars-outside-quoting
              *eshell-current-modifiers* eshell-splice-args)
        (only (schemacs eshell esh-cmd) eshell-pre-rewrite-command-hook)
        (only (schemacs eshell em-glob)
              eshell-glob-load-hook *eshell-glob-splice-results*
              *eshell-glob-include-dot-files* *eshell-glob-include-dot-dot*
              *eshell-glob-case-insensitive* *eshell-glob-show-progress*
              *eshell-error-if-no-glob* *eshell-glob-chars-list*
              *eshell-glob-translate-alist* eshell-glob-initialize
              eshell-no-command-globbing eshell-add-glob-modifier
              eshell-parse-glob-chars *eshell-glob-chars-regexp-cache*
              eshell-glob-chars-regexp eshell-parse-glob-string
              *eshell-glob-matches* *message-shown*
              eshell-glob-recursive-alist eshell--glob-char-p
              eshell--contains-glob-char-p eshell--all-glob-chars-p
              eshell-glob-regexp eshell-glob-p eshell-glob-convert-1
              eshell-glob-convert eshell-expand-glob eshell-extended-glob
              eshell--glob-anything eshell-glob-entries))

(test-begin "schemacs_eshell_em_glob")

(test-equal "option defaults"
  (list #f #f #t #f #f #f
        '(#\] #\[ #\* #\? #\~ #\( #\) #\| #\# #\^)
        '())
  (list (*eshell-glob-splice-results*)
        (*eshell-glob-include-dot-files*)
        (*eshell-glob-include-dot-dot*)
        (*eshell-glob-case-insensitive*)
        (*eshell-glob-show-progress*)
        (*eshell-error-if-no-glob*)
        (*eshell-glob-chars-list*)
        (hook-value eshell-glob-load-hook)))

(test-equal "eshell-glob-chars-regexp is the any-class of glob chars"
  "[]^#(-*?[|~]+"
  (eshell-glob-chars-regexp))

(test-equal "eshell-parse-glob-string marks glob characters"
  (list '("*.c" (#t #f #f))
        '("a*b*.c" (#f #f #f #t #f #f))
        '("a?b*c" (#f #t #f #t #f))
        '("a**b" (#f #t #t #f))
        '("*.c" (#f #f #f)))
  (map (lambda (s)
         (let ((g (eshell-parse-glob-string s)))
           (list g (map (lambda (i)
                          (if (get-text-property i 'eshell-glob-char g) #t #f))
                        (number-sequence 0 (- (string-length g) 1))))))
       '("*.c" "a\\*b*.c" "a?b*c" "a**b" "\\*.c")))

(test-equal "eshell-glob-regexp translates the glob dialect"
  '(("*" "\\`.*\\'")
    ("?" "\\`.\\'")
    ("a?b*" "\\`a.b.*\\'")
    ("[a-c]*.c" "\\`[a-c].*\\.c\\'")
    ("foo#" "\\`foo*\\'")
    ("foo##" "\\`foo+\\'")
    ("x~y*" "\\`x~y.*\\'")
    ("(a|b)" "\\`\\(a\\|b\\)\\'")
    ("a\\*b" "\\`a\\*b\\'"))
  (map (lambda (s) (list s (eshell-glob-regexp (eshell-parse-glob-string s))))
       '("*" "?" "a?b*" "[a-c]*.c" "foo#" "foo##" "x~y*" "(a|b)" "a\\*b")))

(test-equal "eshell-glob-p skips a leading tilde"
  (list '("a*b" 1) '("~a*" 2) '("abc" #f) '("~" #f) '("a\\*b" 1))
  (map (lambda (s) (list s (eshell-glob-p (eshell-parse-glob-string s))))
       '("a*b" "~a*" "abc" "~" "a\\*b")))

(test-equal "eshell--glob-char-p and friends read the property"
  (list #t #f #t #t)
  (let ((g (eshell-parse-glob-string "a?b*c")))
    (list (eshell--glob-char-p g 1)
          (eshell--glob-char-p g 0)
          (if (eshell--contains-glob-char-p g) #t #f)
          (if (eshell--all-glob-chars-p (eshell-parse-glob-string "***")) #t #f))))

(test-equal "eshell-glob-convert-1 applies the dot rules"
  (list (cons "\\`.*\\.c\\'" "\\`\\.")
        (cons "\\`.*\\.c\\'" "\\`\\.")
        (cons "\\`\\..*\\.c\\'" #f)
        (cons "\\`.*\\.c\\'" #f)
        (cons "\\`.*\\.c\\'" "\\`\\.\\.?\\'")
        (cons "\\`.*\\.c\\'" "\\(\\`\\.\\|\\`a\\.c\\'\\)"))
  (list
   (eshell-glob-convert-1 (eshell-parse-glob-string "*.c") #t)
   (eshell-glob-convert-1 (eshell-parse-glob-string "*.c") #f)
   (eshell-glob-convert-1 (eshell-parse-glob-string ".*.c") #t)
   (parameterize ((*eshell-glob-include-dot-files* #t)
                  (*eshell-glob-include-dot-dot* #f))
     (eshell-glob-convert-1 (eshell-parse-glob-string "*.c") #f))
   (parameterize ((*eshell-glob-include-dot-files* #t)
                  (*eshell-glob-include-dot-dot* #f))
     (eshell-glob-convert-1 (eshell-parse-glob-string "*.c") #t))
   (eshell-glob-convert-1 (eshell-parse-glob-string "*.c~a.c") #t)))

(test-equal "eshell-glob-convert splits directories and globs"
  (list (list "./" '(recurse) #t)
        (list "./foo/" (list (cons "\\`.*\\.c\\'" "\\`\\.")) #f)
        (list "./a/" (list 'recurse (cons "\\`b\\'" "\\`\\.")) #f)
        (list "./a/b/c" '() #f)
        (list "./" '(recurse-symlink) #t)
        (list "~/" (list (cons "\\`.*\\.c\\'" "\\`\\.")) #f))
  (list
   (eshell-glob-convert (eshell-parse-glob-string "**/"))
   (eshell-glob-convert (eshell-parse-glob-string "foo/*.c"))
   (eshell-glob-convert (eshell-parse-glob-string "a/**/b"))
   (eshell-glob-convert (eshell-parse-glob-string "a/b/c"))
   (eshell-glob-convert (eshell-parse-glob-string "***/"))
   (eshell-glob-convert (eshell-parse-glob-string "~/*.c"))))

(test-equal "eshell--glob-anything is a propertized star"
  (list #t "*")
  (let ((g eshell--glob-anything))
    (list (get-text-property 0 'eshell-glob-char g) g)))

(test-equal "eshell-no-command-globbing unwraps the first term"
  (list #f '("x") #f '("x") #f '(plain))
  (let ((t1 (list (list 'eshell-expand-glob "x"))))
    (let ((r1 (eshell-no-command-globbing t1)))
      (let ((t2 (list (list 'eshell-splice-args
                            (list 'eshell-expand-glob "x")))))
        (let ((r2 (eshell-no-command-globbing t2)))
          (let ((t3 (list 'plain)))
            (let ((r3 (eshell-no-command-globbing t3)))
              (list r1 t1 r2 t2 r3 t3))))))))

(test-equal "eshell-parse-glob-chars propertizes and moves point"
  '("*" #t 2 #t)
  (with-temp-buffer
    (insert "*a")
    (goto-char 1)
    (let ((r (eshell-parse-glob-chars)))
      (list r (get-text-property 0 'eshell-glob-char r) (point)
            (if (memq eshell-expand-glob (hook-value *eshell-current-modifiers*)) #t #f)))))

(test-equal "eshell-parse-glob-chars returns nil on a non-glob character"
  (list #f 1)
  (with-temp-buffer
    (insert "a")
    (goto-char 1)
    (list (eshell-parse-glob-chars) (point))))

(test-equal "eshell-add-glob-modifier adds the expand modifier"
  (list #t #f)
  (with-temp-buffer
    (eshell-add-glob-modifier)
    (list (if (memq eshell-expand-glob (hook-value *eshell-current-modifiers*)) #t #f)
          (if (memq eshell-splice-args (hook-value *eshell-current-modifiers*)) #t #f))))

(test-assert "eshell-glob-initialize adds local hooks and special chars"
  (with-temp-buffer
    (eshell-glob-initialize)
    (and (memq eshell-parse-glob-chars
               (hook-value eshell-parse-argument-hook))
         (memq eshell-no-command-globbing
               (hook-value eshell-pre-rewrite-command-hook))
         (memq #\* (eshell-special-chars-outside-quoting))
         (memq #\] (eshell-special-chars-outside-quoting)))))

(define *dir* (string-append (make-temp-file "schemacs-em-glob" 'dir) "/"))
(define (touch name)
  (let ((p (open-output-file (string-append *dir* name))))
    (close-port p)))
(touch "a.c")
(touch "b.c")
(touch "c.txt")
(touch ".hidden.c")
(mkdir (string-append *dir* "sub"))
(mkdir (string-append *dir* "sub/deep"))
(touch "sub/d.c")
(touch "sub/deep/e.c")

(define (with-glob-dir thunk)
  (with-temp-buffer
    (set!buffer-default-directory (current-buffer) *dir*)
    (thunk)))

(test-equal "eshell-extended-glob matches a directory fixture"
  (list '("a.c" "b.c")
        '("b.c")
        '("./sub/d.c")
        '("a.c" "b.c" "sub/d.c" "sub/deep/e.c")
        "nomatch*"
        '(".hidden.c"))
  (with-glob-dir
   (lambda ()
     (list (eshell-extended-glob "*.c")
           (eshell-extended-glob "*.c~a.c")
           (eshell-extended-glob "sub/*.c")
           (eshell-extended-glob "**/*.c")
           (eshell-extended-glob "nomatch*")
           (eshell-extended-glob ".*.c")))))

(test-equal "eshell-extended-glob splices results when requested"
  '("nomatch*")
  (with-glob-dir
   (lambda ()
     (parameterize ((*eshell-glob-splice-results* #t))
       (eshell-extended-glob "nomatch*")))))

(test-equal "eshell-extended-glob signals when no glob matches and asked"
  "No matches found: nomatch*"
  (with-glob-dir
   (lambda ()
     (parameterize ((*eshell-error-if-no-glob* #t))
       (guard (ex (else (error-message-string ex)))
         (eshell-extended-glob "nomatch*"))))))

(test-equal "eshell-expand-glob leaves an unglobbed name alone"
  "plain"
  (eshell-expand-glob "plain"))

(test-end)
