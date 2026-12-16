;; Tests for `(schemacs eshell em-dirs)': GNU Emacs's `lisp/eshell/em-dirs.el'.
;; Expectations marked Emacs were measured on installed GNU Emacs 31.1
;; (`emacs -Q --batch`).

(import (scheme base) (scheme write) (scheme file)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (guile) catch)
        (only (schemacs subr) with-temp-buffer)
        (only (schemacs buffer)
              current-buffer default-directory set!buffer-default-directory)
        (only (schemacs editfns) insert goto-char point)
        (only (schemacs search) string-match match-string)
        (only (schemacs core ring)
              make-ring ring-elements ring-length)
        (only (schemacs eshell em-dirs)
              *eshell-pwd-convert-function* *eshell-ask-to-save-last-dir*
              *eshell-cd-shows-directory* *eshell-cd-on-directory*
              *eshell-list-files-after-cd* *eshell-pushd-tohome*
              *eshell-pushd-dextract* *eshell-pushd-dunique*
              *eshell-dirtrack-verbose* *eshell-last-dir-ring-file-name*
              *eshell-last-dir-ring-size* *eshell-last-dir-unique*
              eshell-dirs-initialize eshell-lone-directory-p
              eshell-expand-user-reference eshell-parse-user-reference
              eshell-parse-drive-letter eshell/pwd
              eshell-expand-multiple-dots eshell-find-previous-directory
              eshell/cd eshell-add-to-dir-ring eshell/pushd eshell/popd
              eshell/dirs eshell-read-last-dir-ring
              eshell-write-last-dir-ring eshell-dirstack
              set!eshell-dirstack eshell-last-dir-ring
              set!eshell-last-dir-ring)
        (only (schemacs eshell esh-arg)
              *eshell-current-argument* *eshell-current-quoted*
              *eshell-current-modifiers*)
        (only (schemacs eshell esh-ext) eshell-interpreter-alist)
        (only (schemacs eshell esh-var) eshell-get-variable)
        (only (schemacs files) expand-file-name))

(test-begin "schemacs_eshell_em_dirs")

(define (with-fresh-dirs thunk)
  (with-temp-buffer
    (parameterize ((*eshell-last-dir-ring-file-name* #f))
      (eshell-dirs-initialize)
      (thunk))))

(test-equal "option defaults"
  (list 'always #f #t #f #f #f #f #t 32 #t)
  (list (*eshell-ask-to-save-last-dir*)
        (*eshell-cd-shows-directory*)
        (*eshell-cd-on-directory*)
        (*eshell-list-files-after-cd*)
        (*eshell-pushd-tohome*)
        (*eshell-pushd-dextract*)
        (*eshell-pushd-dunique*)
        (*eshell-dirtrack-verbose*)
        (*eshell-last-dir-ring-size*)
        (*eshell-last-dir-unique*)))

(test-equal "eshell/pwd strips a trailing slash"
  (list "/tmp" "/")
  (list (with-temp-buffer
          (set!buffer-default-directory (current-buffer) "/tmp/")
          (eshell/pwd))
        (with-temp-buffer
          (set!buffer-default-directory (current-buffer) "/")
          (eshell/pwd))))

(test-equal "eshell-expand-user-reference expands a user reference"
  (list (expand-file-name "~/foo") (expand-file-name "~") "a/~/b")
  (list (eshell-expand-user-reference "~/foo")
        (eshell-expand-user-reference "~")
        (eshell-expand-user-reference "a/~/b")))

(test-equal "eshell-expand-multiple-dots expands dot runs"
  (list "a/../../b" "../..")
  (list (eshell-expand-multiple-dots "a/.../b")
        (eshell-expand-multiple-dots "...")))

(test-equal "eshell-parse-user-reference consumes ~ and adds a modifier"
  (list "~" 2 #t)
  (with-temp-buffer
    (insert "~/foo")
    (goto-char 1)
    (parameterize ((*eshell-current-argument* #f)
                   (*eshell-current-quoted* #f)
                   (*eshell-current-modifiers* #f))
      (let ((r (eshell-parse-user-reference)))
        (list r (point) (pair? (*eshell-current-modifiers*)))))))

(test-assert "eshell-lone-directory-p recognizes directories"
  (and (eshell-lone-directory-p "/usr")
       (not (eshell-lone-directory-p "/no-such-dir-xyz"))
       (not (eshell-lone-directory-p "ls"))))

(test-equal "eshell/cd changes directory, updates the ring and returns nil"
  (list #f "/usr/" #f '("/tmp"))
  (with-fresh-dirs
   (lambda ()
     (set!buffer-default-directory (current-buffer) "/tmp/")
     (let ((r (eshell/cd "/usr")))
       (list r (default-directory) (eshell-dirstack)
             (ring-elements (eshell-last-dir-ring)))))))

(test-equal "directory aliases follow cd"
  '("/usr" "/tmp" "/usr" "/tmp")
  (with-fresh-dirs
   (lambda ()
     (set!buffer-default-directory (current-buffer) "/tmp/")
     (eshell/cd "/usr")
     (list (eshell-get-variable "PWD")
           (eshell-get-variable "OLDPWD")
           (eshell-get-variable "+")
           (eshell-get-variable "-")))))

(test-equal "eshell/dirs shows the current directory"
  "/usr "
  (with-fresh-dirs
   (lambda ()
     (set!buffer-default-directory (current-buffer) "/usr/")
     (eshell/dirs #f))))

(test-equal "pushd and popd manage the directory stack"
  (list "/usr/" '("/usr") "/usr /usr " "/usr/" '())
  (with-fresh-dirs
   (lambda ()
     (set!buffer-default-directory (current-buffer) "/usr/")
     (eshell/pushd "/usr")
     (let ((afterpush (list (default-directory)
                            (eshell-dirstack)
                            (eshell/dirs #f))))
       (eshell/popd)
       (list (car afterpush) (cadr afterpush) (caddr afterpush)
             (default-directory)
             (if (pair? (eshell-dirstack)) (eshell-dirstack) '()))))))

(test-equal "ring read keeps newest-first order and skips the current directory"
  '("/b" "/a")
  (let ((f "/tmp/eshell-em-dirs-ring-in"))
    (dynamic-wind
      (lambda ()
        (call-with-output-file f
          (lambda (p) (display "/a\n/b\n" p))))
      (lambda ()
        (with-fresh-dirs
         (lambda ()
           (set!buffer-default-directory (current-buffer) "/tmp/")
           (set!eshell-last-dir-ring (make-ring 32))
           (parameterize ((*eshell-last-dir-ring-file-name* f))
             (eshell-read-last-dir-ring))
           (ring-elements (eshell-last-dir-ring)))))
      (lambda () (when (file-exists? f) (delete-file f))))))

(test-equal "ring write writes oldest first followed by pwd"
  "/a\n/b\n/tmp\n"
  (let ((f "/tmp/eshell-em-dirs-ring-out"))
    (dynamic-wind
      (lambda () #f)
      (lambda ()
        (with-fresh-dirs
         (lambda ()
           (set!buffer-default-directory (current-buffer) "/tmp/")
           (set!eshell-last-dir-ring (make-ring 32))
           (eshell-add-to-dir-ring "/a")
           (eshell-add-to-dir-ring "/b")
           (parameterize ((*eshell-last-dir-ring-file-name* f))
             (eshell-write-last-dir-ring))
           (call-with-input-file f
             (lambda (p)
               (let loop ((cs '()))
                 (let ((c (read-char p)))
                   (if (eof-object? c)
                       (list->string (reverse cs))
                       (loop (cons c cs))))))))))
      (lambda () (when (file-exists? f) (delete-file f))))))

(test-assert "eshell-parse-drive-letter is a procedure"
  (procedure? eshell-parse-drive-letter))

(test-end)
