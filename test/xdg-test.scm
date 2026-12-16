;; Tests for `(schemacs xdg)' - `lisp/xdg.el'.  Every expectation was
;; measured on Emacs 31.1 (`emacs -Q --batch`) first.

(import (scheme base)
        (scheme write)
        (only (guile) call-with-output-file mkdir rmdir)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs env) *process-environment*)
        (only (schemacs fileio) expand-file-name)
        (only (schemacs fns) gethash)
        (only (schemacs xdg)
              xdg-config-home xdg-data-home xdg-config-dirs xdg-data-dirs
              xdg-thumb-uri xdg-thumb-name xdg-desktop-strings
              xdg-desktop-read-file xdg-current-desktop
              xdg-user-dir xdg-user-dirs
              xdg-desktop-group-regexp xdg-desktop-entry-regexp)
        (only (schemacs buffer) get-buffer-create with-current-buffer)
        (only (schemacs editfns) insert point-min goto-char point)
        (only (schemacs search) looking-at match-string))

(test-begin "schemacs_xdg")

(test-equal "config home reads XDG_CONFIG_HOME"
  "/tmp/xdg-test-home"
  (parameterize ((*process-environment*
                  (cons "XDG_CONFIG_HOME=/tmp/xdg-test-home"
                        (*process-environment*))))
    (xdg-config-home)))

(test-equal "the defaults when the variables are absent"
  '("/etc/xdg" "/usr/local/share/" "/usr/share/")
  (parameterize ((*process-environment* '()))
    (append (xdg-config-dirs) (xdg-data-dirs))))

(test-equal "XDG_DATA_DIRS splits on colons and adds slashes"
  '("/a/" "/b/")
  (parameterize ((*process-environment*
                  (cons "XDG_DATA_DIRS=/a:/b" (*process-environment*))))
    (xdg-data-dirs)))

(test-equal "thumbnail uri and name"
  '("file:///foo/bar.jpg" "81535f555fe5a2b57431db532b366429.png")
  (list (xdg-thumb-uri "/foo/bar.jpg")
        (xdg-thumb-name "/foo/bar.jpg")))

(test-equal "desktop strings split on unescaped semicolons"
  '("a" "b;c" "d")
  (xdg-desktop-strings
   (string-append "a;b" (string #\\) ";c;d;")))

(test-equal "desktop strings split plain values"
  '("a" "b" "c")
  (xdg-desktop-strings "a;b;c;"))

(test-equal "the group regexp matches a header"
  '("Desktop Entry")
  (with-current-buffer (get-buffer-create "*xdg-test*")
    (insert "[Desktop Entry]\nName=Test\n")
    (goto-char (point-min))
    (if (looking-at xdg-desktop-group-regexp)
        (list (match-string 1))
        '())))

(test-equal "desktop entry regexp splits key and value"
  '("Name" "Test")
  (with-current-buffer (get-buffer-create "*xdg-test-entry*")
    (insert "Name = Test\n")
    (goto-char (point-min))
    (if (looking-at xdg-desktop-entry-regexp)
        (list (match-string 1) (match-string 2))
        '())))

(test-equal "xdg-desktop-read-file reads a group into a hash table"
  '("Test" "UTF-8" #f)
  (let ((path "/tmp/schemacs-xdg-test.desktop"))
    (call-with-output-file path
      (lambda (p)
        (display "[Desktop Entry]\nType=Application\nName=Test\n" p)
        (display "\n[Other]\nEncoding=UTF-8\n" p)))
    (let ((table (xdg-desktop-read-file path))
          (table2 (xdg-desktop-read-file path "Other")))
      (list (gethash "Name" table)
            (gethash "Encoding" table2)
            (gethash "Name" table2)))))

(let ((dir "/tmp/schemacs-xdg-config"))
  (catch 'system-error (lambda () (mkdir dir)) (lambda a #f))
  (call-with-output-file (string-append dir "/user-dirs.dirs")
    (lambda (p)
      (display "XDG_DESKTOP_DIR=\"$HOME/Desktop\"\n" p)
      (display "XDG_DOCUMENTS_DIR=\"/tmp/Docs\"\n" p)))
  (test-equal "xdg-user-dir reads user-dirs.dirs"
    (list (expand-file-name "~/Desktop") "/tmp/Docs")
    (parameterize ((*process-environment*
                    (cons (string-append "XDG_CONFIG_HOME=" dir)
                          (*process-environment*))))
      (set! xdg-user-dirs #f)
      (list (xdg-user-dir "DESKTOP") (xdg-user-dir "DOCUMENTS"))))
  (catch 'system-error
    (lambda () (delete-file (string-append dir "/user-dirs.dirs")))
    (lambda a #f))
  (catch 'system-error (lambda () (rmdir dir)) (lambda a #f)))

(test-end "schemacs_xdg")
