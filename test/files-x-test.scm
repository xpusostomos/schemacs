;; `(schemacs files-x)`: the directory-local half of `files-x.el`, and
;; the `.dir-locals.scm` machinery of `files.el` underneath it.
;;
;; The file is this tree's: Scheme data read by Scheme's reader, with
;; `#f` for Emacs's all-modes key and `#t`/`#f` for values. Emacs's
;; `.dir-locals.el` is a different file and is not read. Everything
;; else is a measured Emacs 31.1 answer (the collected alist, the
;; empty-mode delete form); the written text is the tree's own and is
;; pinned byte for byte.

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display)
 (only (schemacs frame) new-frame *current-frame* *echo-area-buffer*
       *default-frame-alist* frame-selected-window set-window-buffer!
       *frame-list*)
 (only (schemacs buffer) allocate-buffer *current-buffer* with-current-buffer
       set-buffer-local-value! current-buffer get-buffer buffer-name
       buffer-local-value set!text-editor-file-name)
 (only (schemacs editfns) buffer-string)
 (only (schemacs subr) with-temp-buffer)
 (only (schemacs files) insert-file-contents find-file-noselect write-file
       make-directory file-exists-p delete-file get-file-buffer kill-buffer
       set!dir-local-variables-alist set!file-local-variables-alist
       dir-locals-file dir-locals-file-p dir-locals--file-names
       dir-locals--all-files
       dir-locals-find-file dir-locals-read-from-dir dir-locals-get-class-variables
       dir-locals-collect-variables dir-locals-class-alist
       dir-locals-directory-cache hack-dir-local-variables
       hack-dir-local-variables-non-file-buffer
       dir-local-variables-alist file-local-variables-alist)
 (only (schemacs files-x) add-dir-local-variable delete-dir-local-variable
       modify-dir-local-variable dir-locals-to-string))

(define root "/tmp/schemacs-files-x-test/")
(define file (string-append root ".dir-locals.scm"))

(define (file-text path)
  (with-temp-buffer
    (insert-file-contents path)
    (buffer-string)))

(define *display* (make <test-display>))
(current-display *display*)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))
(define ed (allocate-buffer))
(define frame (new-frame ed 40 100))

(define (fresh-dir!)
  (when (file-exists-p file) (delete-file file))
  ;; A buffer still visiting the deleted file would be reused by the next
  ;; `find-file` and its old text written back, so the tests would read a
  ;; mixture of two groups' settings. (Emacs reuses it too; the fixture
  ;; is what must start clean.)
  (let ((buf (get-file-buffer file)))
    (when buf (kill-buffer buf)))
  (unless (file-exists-p (string-append root "sub/"))
    (make-directory (string-append root "sub/") #t)))

(test-begin "schemacs_files_x")

(parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
               (*frame-list* (list frame)))
  (set-window-buffer! (frame-selected-window frame) ed)
  (*current-buffer* ed)
  (set-buffer-local-value! ed 'default-directory root)

  ;;----------------------------------------------------------------
  ;; The two file names, and which names are dir-locals files.
  ;;----------------------------------------------------------------
  (test-equal "the two dir-locals names"
              '(".dir-locals.scm" ".dir-locals-2.scm")
              (dir-locals--file-names))
  (test-equal "dir-locals-file-p accepts both and nothing else" '(#t #t #f #f #f)
              (list (dir-locals-file-p "/x/.dir-locals.scm")
                    (dir-locals-file-p "/x/.dir-locals-2.scm")
                    (dir-locals-file-p "/x/.dir-locals.scm.bak")
                    (dir-locals-file-p "/x/not-dirlocals.scm")
                    ;; Emacs's file is *not* this tree's: it is Elisp
                    ;; syntax and is left to Emacs.
                    (dir-locals-file-p "/x/.dir-locals.el")))

  ;;----------------------------------------------------------------
  ;; Writing: the same four settings Emacs was measured on.
  ;;----------------------------------------------------------------
  (fresh-dir!)
  (add-dir-local-variable 'fundamental-mode 'fill-column 40 file)
  (add-dir-local-variable 'fundamental-mode 'truncate-lines #t file)
  (add-dir-local-variable 'c-mode 'indent-tabs-mode #f file)
  (add-dir-local-variable "sub/" 'fill-column 60 file)
  (write-file file #f)
  (test-equal "the written file is Scheme data, byte for byte"
              (string-append
               ";;; Directory Local Variables\n"
               ";;; This file is Scheme data; the all-modes entry is keyed by #f.\n\n"
               "((c-mode . ((indent-tabs-mode . #f)))\n"
               " (fundamental-mode . ((truncate-lines . #t)\n"
               "\t\t      (fill-column . 40)))\n"
               " (\"sub/\" . ((fill-column . 60))))\n")
              (file-text file))

  ;;----------------------------------------------------------------
  ;; Deleting the last setting of a mode leaves the C's empty form.
  ;;----------------------------------------------------------------
  (delete-dir-local-variable 'fundamental-mode 'fill-column file)
  (delete-dir-local-variable 'fundamental-mode 'truncate-lines file)
  (write-file file #f)
  (test-equal "deleting both settings leaves the empty mode form"
              (string-append
               ";;; Directory Local Variables\n"
               ";;; This file is Scheme data; the all-modes entry is keyed by #f.\n\n"
               "((c-mode . ((indent-tabs-mode . #f)))\n"
               " (fundamental-mode . ())\n"
               " (\"sub/\" . ((fill-column . 60))))\n")
              (file-text file))

  ;;----------------------------------------------------------------
  ;; Reading back: the class registry, the collector, and the two
  ;; buffer alists `hack-dir-local-variables` fills.
  ;;----------------------------------------------------------------
  (fresh-dir!)
  ;; An Emacs `.dir-locals.el' beside it is a different tree's file: it
  ;; is Elisp syntax and this editor does not read it.
  (call-with-output-file (string-append root ".dir-locals.el")
    (lambda (port)
      (display "((fundamental-mode . ((left-margin . 99))))\n" port)))
  (add-dir-local-variable 'fundamental-mode 'fill-column 40 file)
  (add-dir-local-variable 'fundamental-mode 'truncate-lines #t file)
  (add-dir-local-variable "sub/" 'fill-column 60 file)
  (write-file file #f)

  (test-equal "only the .scm file counts as a dir-locals file"
              (list (string-append root ".dir-locals.scm"))
              (dir-locals--all-files root))
  (test-equal "dir-locals-find-file answers the directory"
              root (dir-locals-find-file (string-append root "sub/x.txt")))
  (let ((class (dir-locals-read-from-dir root)))
    (test-equal "the class is the directory's symbol" (string->symbol root) class)
    ;; The collector asks the *current buffer's* major mode, so run it
    ;; in the fundamental-mode buffer that visits a file under ROOT.
    (with-current-buffer ed
      (set!text-editor-file-name ed (string-append root "x.txt"))
      (set-buffer-local-value! ed 'default-directory root)
      (test-equal "collected for a file directly under it"
                  '((fill-column . 40) (truncate-lines . #t))
                  (dir-locals-collect-variables
                   (dir-locals-get-class-variables class) root '()))
      (set!text-editor-file-name ed (string-append root "sub/x.txt"))
      (set-buffer-local-value! ed 'default-directory (string-append root "sub/"))
      ;; **Measured on Emacs 31.1**: `add-dir-local-variable` with a
      ;; string MODE writes `("sub/" . ((fill-column . 60)))`, and the
      ;; collector's recursion reads that as *rule* entries - the key is
      ;; the symbol `fill-column`, which is no mode, so nothing applies.
      ;; A working subdirectory rule needs one more level,
      ;; `("sub/" . ((fundamental-mode . ((fill-column . 60)))))`, which
      ;; the interactive command does not write. The port reproduces
      ;; Emacs's answer, not the documentation's.
      (test-equal "the string entry add-dir-local-variable writes does not apply"
                  '((fill-column . 40) (truncate-lines . #t))
                  (dir-locals-collect-variables
                   (dir-locals-get-class-variables class) root '()))))

  (with-current-buffer ed
    (set-buffer-local-value! ed 'default-directory root)
    (set!text-editor-file-name ed (string-append root "x.txt"))
    (set!dir-local-variables-alist '())
    (set!file-local-variables-alist '())
    (hack-dir-local-variables)
    ;; The push order is the C's: `dir-locals-collect-mode-variables`
    ;; pushes each setting, then `hack-dir-local-variables` pushes each
    ;; collected setting into `dir-local-variables-alist`, so the
    ;; buffer's lists are the reverse of the file's.
    (test-equal "hack-dir-local-variables fills dir-local-variables-alist"
                '((truncate-lines . #t) (fill-column . 40))
                (dir-local-variables-alist))
    (test-equal "...and file-local-variables-alist with the same settings"
                '((fill-column . 40) (truncate-lines . #t))
                (file-local-variables-alist)))

  ;; A non-file buffer (Dired's case) reads them from default-directory.
  (with-current-buffer ed
    (set!text-editor-file-name ed #f)
    (set-buffer-local-value! ed 'default-directory (string-append root "sub/"))
    (set!dir-local-variables-alist '())
    (set!file-local-variables-alist '())
    (hack-dir-local-variables-non-file-buffer)
    (test-equal "a non-file buffer collects its directory's and its parents'"
                '((truncate-lines . #t) (fill-column . 40))
                (dir-local-variables-alist)))

  ;;----------------------------------------------------------------
  ;; `dir-locals-to-string` and the printer it stands on.
  ;;----------------------------------------------------------------
  (test-equal "the printer writes Scheme's #t and #f"
              "((fundamental-mode . ((truncate-lines . #t)\n(fill-column . #f))))"
              (dir-locals-to-string
               (list (cons 'fundamental-mode
                           (list (cons 'truncate-lines #t)
                                 (cons 'fill-column #f))))))
  (test-equal "a string key is quoted"
              "((\"sub/\" . ((fill-column . 60))))"
              (dir-locals-to-string
               (list (cons "sub/" (list (cons 'fill-column 60))))))

  ;;----------------------------------------------------------------
  ;; The all-modes key: Scheme's `#f` is Emacs's nil.
  ;;----------------------------------------------------------------
  (fresh-dir!)
  (add-dir-local-variable #f 'fill-column 50 file)
  (write-file file #f)
  (test-equal "the all-modes key is written as #f"
              (string-append
               ";;; Directory Local Variables\n"
               ";;; This file is Scheme data; the all-modes entry is keyed by #f.\n\n"
               "((#f . ((fill-column . 50))))\n")
              (file-text file))
  (let ((class (dir-locals-read-from-dir root)))
    (with-current-buffer ed
      (set!text-editor-file-name ed (string-append root "x.txt"))
      (set-buffer-local-value! ed 'default-directory root)
      (test-equal "an all-modes setting applies to any buffer"
                  '((fill-column . 50))
                  (dir-locals-collect-variables
                   (dir-locals-get-class-variables class) root '()))))

  ;;----------------------------------------------------------------
  ;; `modify-dir-local-variable` invalidates the directory's cache
  ;; entry (bug#13860), which `add-dir-local-variable` runs through.
  ;;----------------------------------------------------------------
  (add-dir-local-variable 'fundamental-mode 'left-margin 0 file)
  (test-assert "the cache has no stale entry for the directory"
               (not (assq (string->symbol root) dir-locals-directory-cache))))

(test-end "schemacs_files_x")
