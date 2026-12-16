;; Tests for `(schemacs term)': GNU Emacs's `lisp/term.el'.
;; The expected outputs and text properties were measured on installed
;; GNU Emacs 31.1 (`emacs -Q --batch`) with `term-mode` and
;; `term-emulate-terminal` on the same inputs.

(import (scheme base)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (oop goops) make)
        (only (schemacs test-display) <test-display>)
        (only (schemacs dispnew) current-display)
        (only (schemacs frame) new-frame *current-frame* *frame-list*
              *echo-area-buffer* frame-selected-window set-window-buffer!)
        (only (schemacs buffer) allocate-buffer set-buffer current-buffer
              *current-buffer* get-buffer-create buffer-read-only? buffer-name
              buffer-local-value major-mode current-local-map)
        (only (schemacs files) kill-buffer)
        (only (schemacs editfns) buffer-string point point-min point-max
              buffer-size)
        (only (schemacs process) start-process delete-process process-status
              process-mark process-buffer get-buffer-process
              accept-process-output)
        (only (schemacs textprop) get-text-property)
        (only (schemacs term)
              term-mode term-emulate-terminal term-current-face
              term-width term-height term-char-mode term-line-mode
              term-mode-map term-raw-map term-send-string
              make-term term-exec term-current-row term-current-column
              term-vertical-motion-function term-escape-char
              term-set-escape-char)
        (only (schemacs keyboard) sit-for))

(test-begin "schemacs_term")

(define (with-term thunk)
  (let* ((td (make <test-display>)) (ed (allocate-buffer)))
    (parameterize ((current-display td))
      (let ((fr (new-frame ed 24 80)))
        (parameterize ((*current-frame* fr) (*frame-list* (list fr))
                       (*echo-area-buffer* #f) (*current-buffer* #f))
          (set-window-buffer! (frame-selected-window fr) ed)
          (set-buffer ed)
          (term-mode)
          (let ((proc (start-process "term-test" ed "/bin/cat")))
            (dynamic-wind
              (lambda () #f)
              (lambda () (thunk ed proc))
              (lambda ()
                (when proc (delete-process proc))))))))))

(define (emulate input)
  (with-term
   (lambda (ed proc)
     (term-emulate-terminal proc input)
     (let ((out (buffer-string))
           (faces '()))
       (let loop ((i 1))
         (when (<= i (string-length out))
           (set! faces
                 (cons (get-text-property i 'font-lock-face (current-buffer))
                       faces))
           (loop (+ i 1))))
       (list out (reverse faces) (term-current-face) (point))))))

(test-equal "term-mode sets its mode, size and buffer-local names"
  '(term-mode 79 21 "Term" 0)
  (with-term
   (lambda (ed proc)
     (list (major-mode) (term-width) (floor (term-height))
           (buffer-local-value ed 'mode-name #f) 0))))

(test-equal "plain text, CR and LF"
  '("hello\nworld"
    (term term term term term default term term term term term)
    term 12)
  (emulate "hello\r\nworld"))

(test-equal "CR overwrites from the line start"
  '("Xbc" (term term term) term 2)
  (emulate "abc\rX"))

(test-equal "backspace moves back one column"
  '("aX" (term term) term 3)
  (emulate "ab\bX"))

(test-equal "SGR colour and bold face"
  '("BOLD"
    (((:foreground "red3") term-bold)
     ((:foreground "red3") term-bold)
     ((:foreground "red3") term-bold)
     ((:foreground "red3") term-bold))
    (())
    5)
  (emulate "\x1b[1;31mBOLD\x1b[0m"))

(test-equal "erase to end of line inserts a newline"
  '("\n" (default) term 1)
  (emulate "\x1b[K"))

(test-equal "clear screen fills the erased line"
  '("   two" (default default default term term term) term 7)
  (emulate "one\x1b[2Jtwo"))

(test-equal "TAB expands to the next tab stop in the default face"
  '("        X"
    (default default default default default default default default term)
    term 10)
  (emulate "\tX"))

(test-equal "cursor motion erases from the end of the line"
  '("\n    xy"
    (default default default default default term term)
    term 8)
  (emulate "\x1b[2;5Hxy"))

(test-equal "hide cursor is ignored"
  '("z" (term) term 2)
  (emulate "\x1b[?25lz"))

(test-assert "char mode switches the local map and line mode restores it"
  (with-term
   (lambda (ed proc)
     (let ((line-map (current-local-map)))
       (term-char-mode)
       (let ((char-ok (eq? (current-local-map) term-raw-map)))
         (term-line-mode)
         (and char-ok (eq? (current-local-map) line-map)
              (not (buffer-read-only? ed))))))))

(test-assert "term-send-string reaches the process and the output filter draws it"
  (let* ((td (make <test-display>)) (ed (allocate-buffer)))
    (parameterize ((current-display td))
      (let ((fr (new-frame ed 24 80)))
        (parameterize ((*current-frame* fr) (*frame-list* (list fr))
                       (*echo-area-buffer* #f) (*current-buffer* #f))
          (set-window-buffer! (frame-selected-window fr) ed)
          (set-buffer ed)
          (term-mode)
          (term-exec ed "term-send" "/bin/cat" #f '())
          (let ((proc (get-buffer-process ed)))
            (term-send-string proc "ping\n")
            (let loop ((n 0))
              (let ((s (buffer-string)))
                (cond ((and (>= (string-length s) 4)
                            (string=? (substring s 0 4) "ping"))
                       (delete-process proc)
                       #t)
                      ((>= n 40)
                       (delete-process proc)
                       #f)
                      (else (accept-process-output proc 0.1)
                            (sit-for 0.05)
                            (loop (+ n 1))))))))))))

(test-equal "make-term creates a term buffer with a running process"
  '(#t #t "*term-test2*")
  (let* ((td (make <test-display>)) (ed (allocate-buffer)))
    (parameterize ((current-display td))
      (let ((fr (new-frame ed 24 80)))
        (parameterize ((*current-frame* fr) (*frame-list* (list fr))
                       (*echo-area-buffer* #f) (*current-buffer* #f))
          (set-window-buffer! (frame-selected-window fr) ed)
          (set-buffer ed)
          (let ((buf (make-term "term-test2" "/bin/cat")))
            (let ((proc (get-buffer-process buf)))
              (let ((res (list (eq? (buffer-local-value buf 'major-mode #f) 'term-mode)
                               (and proc (eq? (process-status proc) 'run))
                               (buffer-name buf))))
                (when proc (delete-process proc))
                (kill-buffer buf)
                res))))))))

(test-end)
