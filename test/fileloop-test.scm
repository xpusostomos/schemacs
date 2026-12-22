;; Tests for `(schemacs fileloop)': the iterator, the search/replace loops
;; and `fileloop--case-fold'.  Every expectation was measured on Emacs
;; 31.1 with `(require 'fileloop)' on the same fixture first.

(import
 (scheme base)
 (scheme write)
 (scheme file)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>
       test-display-script set!test-display-script)
 (only (schemacs dispnew) current-display)
 (only (schemacs frame)
       new-frame *current-frame* *echo-area-buffer* *default-frame-alist*
       frame-selected-window set-window-buffer! *frame-list* *current-buffer*)
 (only (schemacs buffer)
       allocate-buffer *current-buffer* current-buffer with-current-buffer
       get-buffer set!buffer-default-directory *case-fold-search*
       buffer-file-name)
 (only (schemacs files)
       make-temp-file make-directory delete-file delete-directory
       get-file-buffer kill-buffer)
 (only (schemacs fileio) file-name-nondirectory)
 (only (schemacs editfns) buffer-string point)
 (only (schemacs subr) error-message-string)
 (only (schemacs keyboard) *unread-command-events* *last-read-event*)
 (only (schemacs core generator)
       iter-next iter-end-of-sequence? iter-end-of-sequence-value)
 (only (schemacs fileloop)
       fileloop--list-to-iterator fileloop--case-fold
       fileloop-initialize-search fileloop-initialize-replace
       fileloop-continue))

;;------------------------------------------------------------------
;; Fixture
;;------------------------------------------------------------------

(define %dir (string-append (make-temp-file "schemacs-fileloop-test" #t) "/"))
(define %a (string-append %dir "a.txt"))
(define %b (string-append %dir "b.txt"))
(define %ra (string-append %dir "ra.txt"))
(define %rb (string-append %dir "rb.txt"))
(define %ca (string-append %dir "ca.txt"))
(define %sa (string-append %dir "sa.txt"))

(define (write-file-text path text)
  (call-with-output-file path
    (lambda (port) (display text port))))

(make-directory %dir #t)
(write-file-text %a "aaa\nbbb\nccc\n")
(write-file-text %b "bbb\n")
(write-file-text %ra "bbb\n")
(write-file-text %rb "bbb bbb\n")
(write-file-text %ca "BBB\n")
(write-file-text %sa "bbb\nccc\n")

(define *display* (make <test-display>))
(current-display *display*)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))
(define ed (allocate-buffer))
(define frame (new-frame ed 24 80))

(define (in-dir thunk)
  (parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
                 (*frame-list* (list frame)) (*current-buffer* ed)
                 (*unread-command-events* '()))
    (set-window-buffer! (frame-selected-window frame) ed)
    (with-current-buffer ed
      (set!buffer-default-directory ed %dir)
      (thunk))))

(define (script . keys)
  (set!test-display-script
   *display*
   (map (lambda (k) (if (char? k) (char->integer k) k))
        (apply append
               (map (lambda (k)
                      (if (string? k) (string->list k) (list k)))
                    keys)))))

(define (current-file-name)
  (file-name-nondirectory (buffer-file-name (current-buffer))))

;;------------------------------------------------------------------
;; Iterator and case folding
;;------------------------------------------------------------------
(test-begin "schemacs_fileloop_basics")

(test-equal "fileloop--list-to-iterator yields the list then ends"
  (list "a" "b" 'end #f)
  (let ((it (fileloop--list-to-iterator (list "a" "b"))))
    (let* ((a (iter-next it))
           (b (iter-next it))
           (end (guard (e ((iter-end-of-sequence? e)
                           (iter-end-of-sequence-value e)))
                  #f)))
      (list a b 'end end))))

(test-equal "fileloop--case-fold follows case-fold-search and search-upper-case"
  (list '(#f #t #f #t) '(#f #t #f #f))
  (let ((fold (lambda ()
                (list (fileloop--case-fold "abc" #f)
                      (fileloop--case-fold "abc" #t)
                      (fileloop--case-fold "ABC" #t)
                      (fileloop--case-fold "abc" 'default)))))
    (list (parameterize ((*case-fold-search* #t)) (fold))
          (parameterize ((*case-fold-search* #f)) (fold)))))

(test-end "schemacs_fileloop_basics")

;;------------------------------------------------------------------
;; Search
;;------------------------------------------------------------------
(test-begin "schemacs_fileloop_search")

(in-dir
 (lambda ()
   (fileloop-initialize-search "bbb" (list %a %b) 'default)
   (fileloop-continue)
   (test-equal "fileloop search finds the first match in the first file"
     '("a.txt" 8)
     (list (current-file-name) (point)))
   (fileloop-continue)
   (test-equal "fileloop-continue moves to the next file's match"
     '("b.txt" 4)
     (list (current-file-name) (point)))
   (test-equal "fileloop-continue stops at the end"
     "All files processed"
     (guard (e (else (error-message-string e)))
       (fileloop-continue)
       'done))))

(test-end "schemacs_fileloop_search")

;;------------------------------------------------------------------
;; Replace
;;------------------------------------------------------------------
(test-begin "schemacs_fileloop_replace")

(in-dir
 (lambda ()
   (script #\Y)
   (fileloop-initialize-replace "bbb" "XXX" (list %ra %rb) 'default)
   (test-equal "fileloop replace with automatic-all runs through every file"
     "All files processed"
     (guard (e (else (error-message-string e)))
       (fileloop-continue)
       'done))
   (test-equal "fileloop replace edits each matching buffer"
     '("XXX\n" "XXX XXX\n")
     (list (with-current-buffer (get-file-buffer %ra) (buffer-string))
           (with-current-buffer (get-file-buffer %rb) (buffer-string))))))

(in-dir
 (lambda ()
   ;; The preceding query-replace left Y as the last input event; the
   ;; command loop would have read a fresh command key before this Lisp
   ;; call, so clear it here as well.
   (parameterize ((*last-read-event* #f))
     (script #\!)
     (fileloop-initialize-replace "bbb" "XXX" (list %sa) 'default)
     ;; Measured on Emacs 31.1: after the automatic replacement the single
     ;; file is exhausted, so fileloop-continue signals "All files processed"
     ;; (as the automatic-all case above does).
     (test-equal "fileloop replace with automatic replaces one file and reports done"
       "All files processed"
       (guard (e (else (error-message-string e)))
         (fileloop-continue)
         'done))
     (test-equal "fileloop replace with automatic replaces one file and stops"
       "XXX\nccc\n"
       (with-current-buffer (get-file-buffer %sa) (buffer-string))))))

(test-end "schemacs_fileloop_replace")
