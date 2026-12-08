;; Tests for `(schemacs filenotify)' over the inotify backend.
;;
;; The events are the kernel's, so each filesystem change is followed by
;; an explicit `inotify-service!' - the drain the front ends run from
;; their waits - which makes the test deterministic.
;;
;; The expectations are GNU Emacs 31.1's answers for the same changes,
;; with its `file-notify-add-watch' on the same files.
;;--------------------------------------------------------------

(import
 (scheme base)

 (only (guile) open-file)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs filenotify)
       file-notify-add-watch file-notify-rm-watch file-notify-valid-p
       file-notify-handle-event make-file-notify)
 (only (schemacs inotify) inotify-service!)
 (only (schemacs files) make-temp-file)
 (only (schemacs fns) nth)
 (only (schemacs subr) error-message-string))

(define %dir (string-append (make-temp-file "filenotify-test" #t) "/"))

(define (write-file name content mode)
  (call-with-port (open-file (string-append %dir name) mode)
    (lambda (out) (display content out))))

(define (collect)
  (let ((events '()))
    (values (lambda (event) (set! events (cons event events)))
            (lambda () (reverse events)))))

(define (string-contains? s needle)
  (let ((n (string-length needle)))
    (let loop ((i 0))
      (cond ((> (+ i n) (string-length s)) #f)
            ((string=? (substring s i (+ i n)) needle) #t)
            (else (loop (+ i 1)))))))

(test-begin "schemacs_filenotify")

;;----------------------------------------------------------------------
;; A file watch: changed, renamed, and the watch's life
;;----------------------------------------------------------------------
(write-file "a.txt" "one\n" "w")
(call-with-values collect
  (lambda (callback events)
    (let* ((path (string-append %dir "a.txt"))
           (desc (file-notify-add-watch path '(change) callback)))
      (test-assert "a file watch is a valid descriptor"
                   (file-notify-valid-p desc))
      (write-file "a.txt" "two\n" "a")
      (inotify-service!)
      (test-equal "a write reports `changed'"
        (list desc 'changed path)
        (car (events)))
      (rename-file path (string-append %dir "b.txt"))
      (inotify-service!)
      ;; Emacs reports the pair as one `renamed'; the watch of the
      ;; renamed file is removed - "the file itself is gone", which is
      ;; Emacs's `file-notify-rm-watch' from
      ;; `file-notify--handle-event`'s stop rule.
      (test-assert "a rename reports `renamed' with both names"
                   (let ((ev (cadr (events))))
                     (and (eq? (nth 1 ev) 'renamed)
                          (string=? (nth 2 ev) path)
                          (string=? (nth 3 ev) (string-append %dir "b.txt")))))
      (test-assert "the renamed file's watch is gone"
                   (not (file-notify-valid-p desc)))
      ;; A stopped event follows the removal - Emacs's own, so that a
      ;; caller knows it must fall back to polling.
      (test-assert "the removal reports `stopped'"
                   (let ((stopped (and (pair? (cddr (events)))
                                       (caddr (events)))))
                     (and stopped (eq? (nth 1 stopped) 'stopped)))))))

;;----------------------------------------------------------------------
;; A directory watch: every file in it is reported, and rm-watch stops
;;----------------------------------------------------------------------
(call-with-values collect
  (lambda (callback events)
    (let ((desc (file-notify-add-watch %dir '(change attribute-change)
                                       callback)))
      (test-assert "a directory watch is valid" (file-notify-valid-p desc))
      (write-file "c.txt" "x\n" "w")
      (inotify-service!)
      (let ((names (map (lambda (ev) (nth 2 ev)) (events))))
        (test-assert "creating a file in the directory is reported"
                     (member (string-append %dir "c.txt") names))
        (test-assert "the event names the watch's descriptor"
                     (equal? desc (car (car (events))))))
      (let ((before (length (events))))
        (file-notify-rm-watch desc)
        (test-assert "rm-watch makes the descriptor invalid"
                     (not (file-notify-valid-p desc)))
        (test-assert "rm-watch sends `stopped'"
                     (let ((last (car (reverse (events)))))
                       (and (eq? (nth 1 last) 'stopped)
                            (> (length (events)) before))))))))

;;----------------------------------------------------------------------
;; `file-notify-handle-event'
;;----------------------------------------------------------------------
(let ((got '()))
  (file-notify-handle-event
   (make-file-notify ':-event '(D changed "f")
                     ':-callback (lambda (desc action file)
                                   (set! got (list desc action file)))))
  ;; The event's fields are the callback's arguments - the C's
  ;; `(apply (file-notify--callback object) (file-notify--event object))'.
  (test-equal "handle-event applies the event to the callback"
    '(D changed "f") got))
(test-assert "handle-event refuses a non-event"
             (guard (e (#t (string-contains? (error-message-string e)
                                             "Not a valid file-notify-event")))
               (file-notify-handle-event '(not an event))))

(test-end "schemacs_filenotify")
