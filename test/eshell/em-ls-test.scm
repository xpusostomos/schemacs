;; Tests for `(schemacs eshell em-ls)': GNU Emacs's
;; `lisp/eshell/em-ls.el'.  Expectations were measured on installed GNU
;; Emacs 31.1 (`emacs -Q --batch`).

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) mkdir chmod open-output-file close-port
              open-output-string get-output-string)
        (only (schemacs subr) with-temp-buffer)
        (only (schemacs buffer) set!buffer-default-directory current-buffer)
        (only (schemacs files) make-temp-file)
        (only (schemacs fns) mapcar)
        (only (schemacs fileio)
              make-symbolic-link file-readable-p file-writable-p
              file-executable-p)
        (only (schemacs textprop) get-text-property)
        (only (schemacs faces) facep)
        (only (schemacs symbol-props) get)
        (only (schemacs eshell esh-util)
              eshell-file-attributes eshell-alias-function-info)
        (only (schemacs eshell em-ls)
              eshell-ls-enable-in-dired eshell-ls-disable-in-dired
              *eshell-ls-date-format* *eshell-ls-initial-args*
              *eshell-ls-dired-initial-args* *eshell-ls-use-in-dired*
              *eshell-ls-default-blocksize* *eshell-ls-exclude-regexp*
              *eshell-ls-exclude-hidden* *eshell-ls-use-colors*
              *eshell-ls-archive-regexp* *eshell-ls-backup-regexp*
              *eshell-ls-product-regexp* *eshell-ls-clutter-regexp*
              *eshell-ls-highlight-alist*
              eshell-ls-filetype-p eshell-ls-applicable
              eshell-ls--expand-wildcards
              eshell/ls eshell-do-ls eshell-ls-printable-size
              eshell-ls-size-string eshell-ls-annotate eshell-ls-file
              eshell-ls-dir eshell-ls-compare-entries
              eshell-ls-sort-entries eshell-ls-files eshell-ls-entries
              eshell-ls-find-column-widths eshell-ls-find-column-lengths
              eshell-ls-decorated-name em-ls-unload-function
              *block-size* *dereference-links* *dir-literal* *error-func*
              *human-readable* *ignore-pattern* *insert-func*
              *listing-style* *numeric-uid-gid* *reverse-list*
              *show-all* *show-almost-all* *show-recursive* *show-size*
              *sort-method* *dired-flag*))

(define (string-prefix? p s)
  (and (<= (string-length p) (string-length s))
       (string=? p (substring s 0 (string-length p)))))

(define (string-suffix? p s)
  (and (<= (string-length p) (string-length s))
       (string=? p (substring s (- (string-length s) (string-length p))
                              (string-length s)))))

(define (string-split-lines s)
  (let loop ((i 0) (start 0) (acc '()))
    (cond ((>= i (string-length s))
           (reverse (if (> i start) (cons (substring s start i) acc) acc)))
          ((char=? (string-ref s i) #\newline)
           (loop (+ i 1) (+ i 1) (cons (substring s start i) acc)))
          (else (loop (+ i 1) start acc)))))


(test-begin "schemacs_eshell_em_ls")

;;------------------------------------------------------------------
;; Fixture: same shape as the Emacs measurement.
;;------------------------------------------------------------------

(define %dir (string-append (make-temp-file "schemacs-em-ls-" 'dir) "/"))

(define (touch-file name content mode)
  (let ((path (string-append %dir name)))
    (let ((port (open-output-file path)))
      (display content port)
      (close-port port))
    (chmod path mode)
    path))

(touch-file "a.txt" "hello" #o644)
(touch-file "run.sh" "#!/bin/sh\n" #o755)
(touch-file ".hidden" "x" #o644)
(touch-file "arc.zip" "x" #o644)
(touch-file "core" "x" #o644)
(touch-file "foo~" "x" #o644)
(touch-file "foo.o" "x" #o644)
(touch-file "texput.log" "x" #o644)
(mkdir (string-append %dir "sub"))
(make-symbolic-link "a.txt" (string-append %dir "ln"))

(define (with-fixture thunk)
  (with-temp-buffer
    (set!buffer-default-directory (current-buffer) %dir)
    (thunk)))

(define (ls-output . args)
  (with-fixture
   (lambda ()
     (let ((out (open-output-string))
           (err (open-output-string)))
       (parameterize ((*eshell-ls-use-colors* #f)
                      (*insert-func*
                       (lambda xs
                         (for-each (lambda (x) (if x (write-string (if (string? x) x (format #f "~a" x)) out)))
                                   xs)))
                      (*error-func*
                       (lambda xs
                         (for-each (lambda (x) (if x (write-string (if (string? x) x (format #f "~a" x)) err)))
                                   xs))))
         (apply eshell-do-ls args))
       (values (get-output-string out) (get-output-string err))))))

;;------------------------------------------------------------------
;; Options and faces.
;;------------------------------------------------------------------

(test-equal "option defaults"
  (list "%Y-%m-%d" '() '() #f 1024 #f #t #t '()
        "\\.\\(t\\(a[rz]\\|gz\\)\\|arj\\|lzh\\|zip\\|[zZ]\\|gz\\|bz2\\|xz\\|deb\\|rpm\\)\\'"
        "\\(\\`\\.?#\\|\\(\\.bak\\|~\\)\\'\\)"
        "\\.\\(elc\\|o\\(bj\\)?\\|a\\|lib\\|res\\)\\'"
        "\\(^texput\\.log\\|^core\\)\\'")
  (list (*eshell-ls-date-format*)
        (*eshell-ls-initial-args*)
        (*eshell-ls-dired-initial-args*)
        (*eshell-ls-use-in-dired*)
        (*eshell-ls-default-blocksize*)
        (*eshell-ls-exclude-regexp*)
        (*eshell-ls-exclude-hidden*)
        (*eshell-ls-use-colors*)
        (*eshell-ls-highlight-alist*)
        (*eshell-ls-archive-regexp*)
        (*eshell-ls-backup-regexp*)
        (*eshell-ls-product-regexp*)
        (*eshell-ls-clutter-regexp*)))

(test-equal "all faces exist"
  '(#t #t #t #t #t #t #t #t #t #t #t)
  (map facep
       '(eshell-ls-directory eshell-ls-symlink eshell-ls-executable
         eshell-ls-readonly eshell-ls-unreadable eshell-ls-special
         eshell-ls-missing eshell-ls-archive eshell-ls-backup
         eshell-ls-product eshell-ls-clutter)))

(test-equal "eshell/ls is registered with its properties"
  '(#t #t #t)
  (list (if (eshell-alias-function-info "ls") #t #f)
        (if (get 'eshell/ls 'eshell-no-numeric-conversions) #t #f)
        (if (get 'eshell/ls 'eshell-filename-arguments) #t #f)))

;;------------------------------------------------------------------
;; filetype and applicability.
;;------------------------------------------------------------------

(test-equal "filetype-p reads the mode's first character"
  '(#t #f #f)
  (with-fixture
   (lambda ()
     (let ((attrs (eshell-file-attributes "a.txt" 'string)))
       (list (eshell-ls-filetype-p attrs #\-)
             (eshell-ls-filetype-p attrs #\d)
             (eshell-ls-filetype-p attrs #\l))))))

(test-equal "applicable for owner, group and other"
  '(#t #t #f)
  (with-fixture
   (lambda ()
     (let ((attrs (eshell-file-attributes "a.txt" 'string)))
       (list (eshell-ls-applicable attrs 1 file-readable-p "a.txt")
             (eshell-ls-applicable attrs 2 file-writable-p "a.txt")
             (eshell-ls-applicable attrs 3 file-executable-p "a.txt"))))))

(test-equal "applicable executable for script"
  #t
  (with-fixture
   (lambda ()
     (let ((attrs (eshell-file-attributes "run.sh" 'string)))
       (if (eshell-ls-applicable attrs 3 file-executable-p "run.sh") #t #f)))))

;;------------------------------------------------------------------
;; Decoration and faces.
;;------------------------------------------------------------------

(define (decorated-face name)
  (with-fixture
   (lambda ()
     (parameterize ((*eshell-ls-use-colors* #t))
       (let ((attrs (eshell-file-attributes name 'string)))
         (get-text-property
          0 'font-lock-face
          (eshell-ls-decorated-name (if attrs (cons name attrs) (cons name #f)))))))))

(test-equal "decorated-name picks Emacs's faces"
  (list #f 'eshell-ls-directory 'eshell-ls-symlink 'eshell-ls-clutter
        'eshell-ls-archive 'eshell-ls-missing 'eshell-ls-executable
        'eshell-ls-backup 'eshell-ls-product 'eshell-ls-clutter)
  (map decorated-face
       '("a.txt" "sub" "ln" "core" "arc.zip" "missing" "run.sh"
         "foo~" "foo.o" "texput.log")))

(test-equal "no colors means no face property"
  #f
  (with-fixture
   (lambda ()
     (parameterize ((*eshell-ls-use-colors* #f))
       (get-text-property 0 'font-lock-face
                          (eshell-ls-decorated-name
                           (cons "sub" (eshell-file-attributes "sub" 'string))))))))

;;------------------------------------------------------------------
;; Sizing.
;;------------------------------------------------------------------

(test-equal "size-string pads to the width"
  "  0"
  (with-fixture
   (lambda ()
     (parameterize ((*eshell-ls-use-colors* #f)
                    (*human-readable* #f)
                    (*block-size* 1024))
       (eshell-ls-size-string (eshell-file-attributes "a.txt" 'string) 3)))))

(test-equal "printable-size human-readable and blocks"
  '("2k" "2048")
  (with-fixture
   (lambda ()
     (list (parameterize ((*human-readable* 1024) (*block-size* 1024)
                          (*eshell-ls-use-colors* #f))
             (eshell-ls-printable-size 2048))
           (parameterize ((*human-readable* #f) (*block-size* 1024)
                          (*eshell-ls-use-colors* #f))
             (eshell-ls-printable-size 2048))))))

;;------------------------------------------------------------------
;; Sorting.
;;------------------------------------------------------------------

(test-equal "sort-entries unsorted, by-extension, reverse"
  '(("c" "a" "b")
    ("c" "a.c" "b.x")
    ("b.x" "a.c" "c"))
  (list
   (parameterize ((*sort-method* 'unsorted))
     (mapcar car (eshell-ls-sort-entries (list (cons "b" #f) (cons "a" #f) (cons "c" #f)))))
   (parameterize ((*sort-method* 'by-extension))
     (mapcar car (eshell-ls-sort-entries (list (cons "b.x" #f) (cons "a.c" #f) (cons "c" #f)))))
   (parameterize ((*sort-method* 'by-extension) (*reverse-list* #t))
     (mapcar car (eshell-ls-sort-entries (list (cons "b.x" #f) (cons "a.c" #f) (cons "c" #f)))))))

;;------------------------------------------------------------------
;; Wildcards.
;;------------------------------------------------------------------

(test-equal "wildcard expansion returns relative names"
  '("a.txt")
  (with-fixture
   (lambda ()
     (eshell-ls--expand-wildcards "*.txt"))))

;;------------------------------------------------------------------
;; Listing output, measured on Emacs 31.1 with the same fixture.
;;------------------------------------------------------------------

(test-equal "-1 lists names sorted"
  '("a.txt" "arc.zip" "core" "foo.o" "foo~" "ln" "run.sh" "sub" "texput.log")
  (call-with-values (lambda () (ls-output "-1"))
    (lambda (out err) (string-split-lines out))))

(test-equal "-1 -a includes dotfiles"
  '("." ".." ".hidden" "a.txt" "arc.zip" "core" "foo.o" "foo~" "ln" "run.sh" "sub" "texput.log")
  (call-with-values (lambda () (ls-output "-1" "-a"))
    (lambda (out err) (string-split-lines out))))

(test-equal "-d lists the directory entry itself"
  '("sub")
  (call-with-values (lambda () (ls-output "-1" "-d" "sub"))
    (lambda (out err) (string-split-lines out))))

(test-equal "-r reverses"
  '("texput.log" "sub" "run.sh" "ln" "foo~" "foo.o" "core" "arc.zip" "a.txt")
  (call-with-values (lambda () (ls-output "-1" "-r"))
    (lambda (out err) (string-split-lines out))))

(test-equal "-X sorts by extension"
  '("core" "foo~" "ln" "sub" "texput.log" "foo.o" "run.sh" "a.txt" "arc.zip")
  (call-with-values (lambda () (ls-output "-1" "-X"))
    (lambda (out err) (string-split-lines out))))

(test-equal "-S sorts by size"
  '("run.sh" "a.txt" "arc.zip")
  (call-with-values (lambda () (ls-output "-1" "-S" "a.txt" "run.sh" "arc.zip"))
    (lambda (out err) (string-split-lines out))))

(test-equal "-R lists directories recursively"
  '(".:" "a.txt" "arc.zip" "core" "foo.o" "foo~" "ln" "run.sh" "sub" "texput.log"
    "" "sub:")
  (call-with-values (lambda () (ls-output "-1" "-R"))
    (lambda (out err) (string-split-lines out))))

(test-equal "missing file goes to the error function"
  '("" "missing: No such file or directory\n")
  (call-with-values (lambda () (ls-output "-1" "missing"))
    (lambda (out err) (list out err))))

(test-equal "-l produces a long line per entry"
  (list #t #t #t #t)
  (call-with-values (lambda () (ls-output "-l"))
    (lambda (out err)
      (let ((lines (string-split-lines out)))
        (list (if (string=? (car lines) "total 0") #t #f)
              (let ((l (list-ref lines 1)))
                (if (and (string-prefix? "-rw-r--r--   1 " l)
                         (string-suffix? " a.txt" l)) #t #f))
              (let* ((ln (let loop ((ls lines))
                           (cond ((null? ls) "")
                                 ((string-suffix? " ln -> a.txt" (car ls)) (car ls))
                                 (else (loop (cdr ls)))))))
                (if (string-prefix? "lrwxrwxrwx   1 " ln) #t #f))
              (let* ((sub (let loop ((ls lines))
                            (cond ((null? ls) "")
                                  ((string-suffix? " sub" (car ls)) (car ls))
                                  (else (loop (cdr ls)))))))
                (if (string-prefix? "drwxr-xr-x   2 " sub) #t #f)))))))

(test-end)
