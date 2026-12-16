;; Tests for `(schemacs eshell em-pred)': GNU Emacs's `lisp/eshell/em-pred.el'.
;; Expectations marked Emacs were measured on installed GNU Emacs 31.1
;; (`emacs -Q --batch`).

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) mkdir open-output-file close-port chmod)
        (only (schemacs subr) with-temp-buffer error-message-string
              string-prefix-p)
        (only (schemacs buffer) current-buffer set!buffer-default-directory
              hook-value)
        (only (schemacs editfns) insert point point-min point-max goto-char)
        (only (schemacs files) make-temp-file file-name-extension)
        (only (schemacs keymap) lookup-key)
        (only (schemacs character) kbd)
        (only (schemacs fileio) make-symbolic-link file-user-uid file-group-gid)
        (only (schemacs eshell esh-arg)
              eshell-parse-argument-hook eshell-parse-arguments)
        (only (schemacs eshell esh-cmd)
              eshell-cmd-initialize eshell-do-eval)
        (only (schemacs eshell em-glob)
              eshell-glob-initialize eshell-parse-glob-chars
              *eshell-error-if-no-glob*)
        (only (schemacs eshell em-pred)
              eshell-pred-load-hook *eshell-predicate-alist*
              *eshell-modifier-alist* eshell-predicate-help-string
              eshell-modifier-help-string eshell-pred-mode-map
              eshell-pred-mode eshell-display-predicate-help
              eshell-display-modifier-help eshell-pred-initialize
              eshell-apply-modifiers eshell-parse-arg-modifier
              eshell-parse-modifiers eshell-add-pred-func
              eshell-get-comparison-modifier-argument
              eshell-get-numeric-modifier-argument
              eshell-get-delimited-modifier-argument
              eshell-pred-user-or-group eshell-pred-file-time
              eshell-pred-file-type eshell-pred-file-mode
              eshell-pred-file-links eshell-pred-file-size
              eshell-pred-substitute eshell-include-members
              eshell-join-members eshell-split-members))

(test-begin "schemacs_eshell_em_pred")

;;------------------------------------------------------------------
;; Fixture: a directory with a regular file, an executable, a
;; subdirectory and a symlink.
;;------------------------------------------------------------------

(define %dir (string-append (make-temp-file "schemacs-em-pred-" 'dir) "/"))

(define (touch-file name content mode)
  (let ((path (string-append %dir name)))
    (let ((port (open-output-file path)))
      (display content port)
      (close-port port))
    (chmod path mode)
    path))

(touch-file "a.txt" "hello" #o644)
(touch-file "run.sh" "#!/bin/sh\n" #o755)
(mkdir (string-append %dir "sub"))
(make-symbolic-link "a.txt" (string-append %dir "ln"))

(define %files (map (lambda (name) (string-append %dir name))
                    '("a.txt" "run.sh" "sub" "ln")))

(define (apply-mods text lst)
  (guard (e (else (list 'error (error-message-string e))))
    (with-temp-buffer
      (insert text)
      (goto-char (point-min))
      (let* ((r (eshell-parse-modifiers))
             (preds (car r))
             (mods (cdr r)))
        (eshell-apply-modifiers lst preds mods text)))))

;;------------------------------------------------------------------
;; The options and the two alists.
;;------------------------------------------------------------------

(test-equal "the alists have Emacs's entries in order" ; Emacs: (28 19)
  (list '()
        '(#\/ #\. #\= #\p #\@ #\% #\r #\w #\x #\A #\I #\E #\R #\W #\X
             #\s #\S #\t #\U #\G #\* #\l #\u #\g #\a #\m #\c #\L)
        '(#\E #\L #\U #\C #\h #\i #\x #\r #\e #\t #\q #\u #\o #\O
             #\j #\S #\R #\g #\s))
  (list (hook-value eshell-pred-load-hook)
        (map car (*eshell-predicate-alist*))
        (map car (*eshell-modifier-alist*))))

(test-assert "the help strings are present"
  (and (string? eshell-predicate-help-string)
       (string? eshell-modifier-help-string)
       (> (string-length eshell-predicate-help-string) 100)
       (> (string-length eshell-modifier-help-string) 100)))

(test-equal "pred mode map binds the two help commands as symbols"
  (list 'eshell-display-predicate-help 'eshell-display-modifier-help)
  (list (lookup-key eshell-pred-mode-map (kbd "C-c M-q"))
        (lookup-key eshell-pred-mode-map (kbd "C-c M-m"))))

;;------------------------------------------------------------------
;; Modifiers on lists and strings (all Emacs-measured).
;;------------------------------------------------------------------

(test-equal "list modifiers"
  (list '("a" "a" "b" "c")
        '("a" "b" "c")
        '("c" "b" "a")
        '("b" "a")
        "A:B"
        '("txt" "c"))
  (list (apply-mods ":o" '("b" "a" "c" "a"))
        (apply-mods ":o:u" '("b" "a" "c" "a"))
        (apply-mods ":O" '("b" "a" "c"))
        (apply-mods ":R" '("a" "b"))
        (apply-mods ":U:j/:/" '("a" "b"))
        (apply-mods ":t:e" '("/x/a.txt" "/y/b.c"))))

(test-equal "substitution, include and exclude"
  (list '("bAnana" "cAt")
        '("bAnAnA" "cAt")
        '("abc" "apple")
        '("xyz")
        '("aa")
        '("X"))
  (list (apply-mods ":s/a/A/" '("banana" "cat"))
        (apply-mods ":gs/a/A/" '("banana" "cat"))
        (apply-mods ":i/^a/" '("abc" "xyz" "apple"))
        (apply-mods ":x/^a/" '("abc" "xyz" "apple"))
        (apply-mods ":s/\\(a\\)/\\1\\1/" '("a"))
        (apply-mods ":s/a\\/b/X/" '("a/b"))))

(test-equal "split and join"
  (list '(("a" "b" "c") ("d" "e"))
        '(("a" "b") ("c")))
  (list (apply-mods ":S/:/" '("a:b:c" "d:e"))
        (apply-mods ":S" '("a b" "c"))))

(test-equal "a string input that yields one result is unboxed"
  (list "ABC" '("a" "b" "c"))
  (list (apply-mods ":U" "abc")
        (apply-mods ":S/:/" "a:b:c")))

(test-equal "an empty list stays an empty list"
  '()
  (apply-mods ":U" '()))

(test-equal "substitution failure is Emacs's error"
  '(error "zzz: substitution failed")
  (apply-mods ":s/a/A/" '("zzz")))

(test-equal "parse errors match Emacs's messages"
  (list '(error "Unknown modifier character `Q'")
        '(error "Unknown predicate character `z'")
        '(error "Predicate or modifier ended prematurely")
        '(error "Unknown modifier character `''")
        '(error "Invalid function predicate `x'")
        '(error "Invalid function modifier `x'"))
  (list (apply-mods ":Q" '("a"))
        (apply-mods "z" '("a"))
        (apply-mods ":g" '("a"))
        (apply-mods ":'x" '("a"))
        (apply-mods "'x" '("a"))
        (apply-mods "|x" '("a"))))

(test-equal "empty modifier string filters nothing"
  '("a")
  (apply-mods "" '("a")))

(test-equal "function predicates and modifiers use the Scheme reader"
  (list (list (string-append %dir "a.txt"))
        '("a!" "b!")
        '("aa"))
  (list (apply-mods
         "'(lambda (file) (let ((ext (file-name-extension file))) (and ext (string=? ext \"txt\"))))"
         %files)
        (apply-mods "|(lambda (x) (string-append x \"!\"))" '("a" "b"))
        (apply-mods "'(lambda (f) (string-prefix-p \"a\" f))"
                    '("aa" "ba"))))

;;------------------------------------------------------------------
;; File predicates against the fixture (Emacs-measured).
;;------------------------------------------------------------------

(test-equal "file type predicates"
  (list (list (string-append %dir "sub"))
        (list (string-append %dir "a.txt")
              (string-append %dir "run.sh"))
        (list (string-append %dir "ln"))
        (list (string-append %dir "run.sh"))
        (list (string-append %dir "run.sh")
              (string-append %dir "sub")
              (string-append %dir "ln"))
        '())
  (list (apply-mods "/" %files)
        (apply-mods "." %files)
        (apply-mods "@" %files)
        (apply-mods "*" %files)
        (apply-mods "x" %files)
        (apply-mods "-@" %files)))

(test-equal "mode, ownership, links and size predicates"
  (list %files %files %files
        (list (string-append %dir "a.txt")
              (string-append %dir "ln"))
        (list (string-append %dir "sub"))
        (list (string-append %dir "a.txt")
              (string-append %dir "run.sh")
              (string-append %dir "ln"))
        %files %files %files)
  (list (apply-mods "r" %files)
        (apply-mods "w" %files)
        (apply-mods "U" %files)
        (apply-mods "L-6" %files)
        (apply-mods "l+1" %files)
        (apply-mods "l1" %files)
        (apply-mods "Lk+0" %files)
        (apply-mods "Lp+0" %files)
        (apply-mods "Lm+0" %files)))

(test-equal "inverted and followed predicates"
  (list (list (string-append %dir "a.txt")
              (string-append %dir "run.sh")
              (string-append %dir "ln"))
        (list (string-append %dir "run.sh")
              (string-append %dir "sub")))
  (list (apply-mods "^-/" %files)
        (apply-mods "-x" %files)))

(test-equal "time predicates against recently made files"
  (list %files '() %files '())
  (list (apply-mods "as+0" %files)
        (apply-mods "as-0" %files)
        (apply-mods "ms+0" %files)
        (apply-mods "mM-0" %files)))

(test-equal "user and group predicates"
  (list %files %files)
  (list (apply-mods (format #f "u~a" (file-user-uid)) %files)
        (apply-mods (format #f "g~a" (file-group-gid)) %files)))

(test-equal "a predicate that matches nothing: empty or error-if-no-glob"
  (list '() '(error "No matches found: (%)"))
  (list (apply-mods "%" %files)
        (parameterize ((*eshell-error-if-no-glob* #t))
          (apply-mods "%" %files))))

(test-equal "malformed predicate arguments"
  (list '(error "Unknown predicate character `d'")
        '(error "Malformed user name string for modifier `u'")
        '(error "Malformed access time modifier `a'"))
  (list (apply-mods "%d" %files)
        (apply-mods "u" %files)
        (apply-mods "a-w-1" %files)))

;;------------------------------------------------------------------
;; Primitive modifier-argument readers.
;;------------------------------------------------------------------

(test-equal "comparison and numeric modifier arguments"
  (list #t 5 3 #f)
  (with-temp-buffer
    (insert "-5")
    (goto-char (point-min))
    (let* ((cmp (eshell-get-comparison-modifier-argument))
           (n (eshell-get-numeric-modifier-argument)))
      (list (cmp 1 2) n (point) (cmp 2 1)))))

(test-equal "delimited modifier argument unescapes its delimiter"
  (list "a/b" 7)
  (with-temp-buffer
    (insert "/a\\/b/")
    (goto-char (point-min))
    (let ((content (eshell-get-delimited-modifier-argument)))
      (list content (point)))))

;;------------------------------------------------------------------
;; The argument-parser hook: ordering and real evaluation.
;;------------------------------------------------------------------

(test-assert "eshell-pred-initialize puts the modifier hook before glob chars"
  (with-temp-buffer
    (eshell-glob-initialize)
    (eshell-pred-initialize)
    (let loop ((hooks (hook-value eshell-parse-argument-hook))
               (i 0) (pred #f) (glob #f))
      (cond ((null? hooks) (and pred glob (< pred glob)))
            ((eq? (car hooks) eshell-parse-arg-modifier) (loop (cdr hooks) (+ i 1) i glob))
            ((eq? (car hooks) eshell-parse-glob-chars) (loop (cdr hooks) (+ i 1) pred i))
            (else (loop (cdr hooks) (+ i 1) pred glob))))))

(define (parse-and-eval line)
  (with-temp-buffer
    (set!buffer-default-directory (current-buffer) %dir)
    (eshell-cmd-initialize)
    (eshell-glob-initialize)
    (eshell-pred-initialize)
    (insert line)
    (goto-char (point-max))
    (map (lambda (arg)
           (let ((result (eshell-do-eval
                          (list 'eshell-do-command arg) #t)))
             (cadr result)))
         (eshell-parse-arguments (point-min) (point-max)))))

(test-equal "a parsed argument modifier is applied when evaluated"
  (list '("echo" "ABC")
        '("echo" "A.TXT")
        '("echo" "txt"))
  (list (parse-and-eval "echo abc(:U)")
        (parse-and-eval "echo a.txt(:U)")
        (parse-and-eval "echo a.txt(:e)")))

(test-end "schemacs_eshell_em_pred")
