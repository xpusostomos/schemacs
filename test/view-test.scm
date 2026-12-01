(import
 (scheme base)
 (scheme char)
 (only (guile) call-with-output-file delete-file mkdir rmdir setvbuf)

 (schemacs buffer)
 (schemacs editfns)
 (schemacs frame)
 (schemacs view)
 (only (schemacs fns) line-number-at-pos)
 (only (schemacs files) find-file-noselect find-file-read-only kill-buffer)
 (only (schemacs simple) read-only-mode special-mode view-read-only
       view-read-only-p)
 (only (schemacs window) switch-to-buffer)
 (only (srfi 64) test-assert test-equal test-begin test-end))

;; view.el's tests: entering and leaving View mode, the read-only state it
;; saves and restores, the scroll and search commands, and the
;; `read-only-mode` integration.
;;
;; The expectations are the C's own rules (`view.el`), checked against
;; `emacs -Q --batch' where the answer is a position or a state - the
;; scroll commands' positions are asserted as the rule (a page moves the
;; window start forward, a line moves it one line), because a window's
;; pixel geometry differs between the two editors.

(setvbuf (current-output-port) 'none)

(test-begin "schemacs_editor_view")

;; One frame for the whole file, as dired-mode-test does: without it every
;; command that reads the current buffer dies.
(*current-frame* (new-frame (allocate-buffer) 24 80))

;; The scroll commands ask the display for a screen-line scroll through
;; this seam; a headless test has no display, so it is off and the
;; commands take their line-arithmetic fallback (which is the path
;; `simple.scm` keeps for a window with no display to ask).

(define root "/tmp/schemacs-view-tests")
(define file (string-append root "/view.txt"))

(define (fixture!)
  (guard (e (#t #f)) (delete-file file))
  (guard (e (#t #f)) (rmdir root))
  (guard (e (#t #f)) (mkdir root))
  (call-with-output-file file
    (lambda (p)
      (let loop ((i 1))
        (when (<= i 40)
          (display (string-append "line " (number->string i) "\n") p)
          (loop (+ i 1)))))))

(fixture!)

(define (temp-buffer name text)
  (let ((b (get-buffer-create name)))
    (set-buffer b)
    (erase-buffer)
    (insert text)
    (goto-char (point-min))
    b))

;; ------------------------------------------------------------------
;; view-file, entering and leaving

(test-equal "view-file shows the file, read-only, in View mode"
  (list #t #t #f file)
  (let ()
    (view-file file)
    (list (view-mode-variable)
          (buffer-read-only? (current-buffer))
          (buffer-local-value (current-buffer) 'view-old-buffer-read-only #t)
          (buffer-file-name (current-buffer)))))

(test-equal "View-exit leaves View mode and restores the read-only state"
  (list #f #f)
  (let ()
    (view-file file)
    (View-exit)
    (list (view-mode-variable) (buffer-read-only? (current-buffer)))))

(test-assert "view-file's exit action kills a buffer it created, not one already visited"
  (let ()
    ;; `view-file' passes `kill-buffer-if-not-modified' only when the file
    ;; had no buffer; after the first visit it must not kill the buffer.
    (let ((b (find-file-noselect file)))
      (set-buffer b)
      (view-file file)
      (View-exit)
      (buffer-live-p b))))

;; ------------------------------------------------------------------
;; a buffer that was read-only before View mode gets that back

(test-equal "View-exit restores the buffer's own read-only state"
  (list #t #t #t #f)
  (let ((b (temp-buffer "*view-readonly*" "hello\n")))
    (set-buffer b)
    (set!buffer-read-only b #t)
    (view-mode-enter)
    (let ((during (list (view-mode-variable) (buffer-read-only? b)
                        (view-old-buffer-read-only))))
      (View-exit)
      (list (car during) (cadr during) (caddr during)
            (view-mode-variable)))))

(test-equal "View-exit-and-edit clears the saved read-only state"
  (list #f #f)
  (let ((b (temp-buffer "*view-edit*" "hello\n")))
    (set-buffer b)
    (set!buffer-read-only b #t)
    (view-mode-enter)
    (View-exit-and-edit)
    (list (view-mode-variable) (buffer-read-only? b))))

;; ------------------------------------------------------------------
;; moving and scrolling

(test-equal "View-goto-line puts point on the requested line"
  5
  (let ((b (temp-buffer "*view-goto*" "")))
    (set-buffer b)
    (insert (let loop ((i 1) (s ""))
              (if (> i 10) s
                  (loop (+ i 1) (string-append s "l" (number->string i) "\n")))))
    (view-mode-enter)
    (View-goto-line 5)
    (line-number-at-pos)))

(test-assert "View-scroll-page-forward moves the window start forward"
  (let ((b (temp-buffer "*view-scroll*" "")))
    (set-buffer b)
    (insert (let loop ((i 1) (s ""))
              (if (> i 100) s
                  (loop (+ i 1) (string-append s "line " (number->string i) "\n")))))
    (goto-char (point-min))
    (switch-to-buffer b)
    (view-mode-enter)
    (parameterize ((*window-scroll-function* #f))
      (let ((before (window-start (selected-window))))
        (View-scroll-page-forward)
        (> (window-start (selected-window)) before)))))

(test-assert "View-scroll-line-forward moves it by one line's worth"
  (let ((b (temp-buffer "*view-sline*" "")))
    (set-buffer b)
    (insert (let loop ((i 1) (s ""))
              (if (> i 40) s
                  (loop (+ i 1) (string-append s "line " (number->string i) "\n")))))
    (goto-char (point-min))
    (switch-to-buffer b)
    (view-mode-enter)
    (parameterize ((*window-scroll-function* #f))
      (let* ((w (selected-window))
             (before (window-start w))
             (line-before (begin (goto-char before) (line-number-at-pos))))
        (View-scroll-line-forward)
        (goto-char (window-start w))
        (and (> (window-start w) before)
             (= (line-number-at-pos) (+ line-before 1)))))))

;; ------------------------------------------------------------------
;; searching

(test-equal "view-search finds the line and highlights the match"
  (list 3 #t 'highlight)
  (let ((b (temp-buffer "*view-search*" "alpha\nbeta\ngamma\n")))
    (set-buffer b)
    (view-mode-enter)
    (View-search-regexp-forward 1 "gamma")
    (list (line-number-at-pos)
          (if (view-overlay) #t #f)
          (overlay-get (view-overlay) 'face))))

(test-equal "View-search-regexp-backward finds an earlier match"
  1
  (let ((b (temp-buffer "*view-search-b*" "alpha\nbeta\ngamma\n")))
    (set-buffer b)
    (goto-char (point-max))
    (view-mode-enter)
    (View-search-regexp-backward 1 "alpha")
    (line-number-at-pos)))

;; ------------------------------------------------------------------
;; page sizes

(test-equal "view-page-size-default answers the encoded page size"
  (list 5 #f #f)
  (list (view-page-size-default 5)
        (view-page-size-default 0)
        (view-page-size-default 100000)))

;; ------------------------------------------------------------------
;; kill-buffer-if-not-modified

(test-assert "kill-buffer-if-not-modified kills an unmodified buffer"
  (let ((b (temp-buffer "*view-kill*" "x")))
    ;; Inserting marks the buffer modified; a buffer a visitor has just
    ;; read is not, which is the state `view-file' relies on.
    (set-buffer-modified-p #f)
    (kill-buffer-if-not-modified b)
    (not (buffer-live-p b))))

(test-assert "kill-buffer-if-not-modified spares a modified one"
  (let ((b (temp-buffer "*view-keep*" "x")))
    (set-buffer-modified-p #t)
    (kill-buffer-if-not-modified b)
    (let ((live (buffer-live-p b)))
      (set-buffer-modified-p #f)
      (kill-buffer b)
      live)))

;; ------------------------------------------------------------------
;; read-only-mode and view-read-only

(test-equal "read-only-mode with view-read-only enters View mode"
  (list #t #t)
  (let ((b (temp-buffer "*view-ro*" "hello\n")))
    (parameterize ((view-read-only #t))
      (set-buffer b)
      (read-only-mode 1)
      (list (buffer-read-only? b) (view-mode-variable)))))

(test-equal "turning read-only off leaves View mode and records view-read-only"
  (list #f #f #t)
  (let ((b (temp-buffer "*view-ro-off*" "hello\n")))
    (parameterize ((view-read-only #t))
      (set-buffer b)
      (read-only-mode 1)
      (read-only-mode 0)
      (list (view-mode-variable) (buffer-read-only? b)
            (if (buffer-local-value b 'view-read-only #f) #t #f)))))

;; ------------------------------------------------------------------
;; View mode and special modes

;; `view-buffer` (`view.el:266`) refuses a buffer whose major mode has
;; the `special' mode-class: such modes have their own View-like
;; bindings. Measured on Emacs 31.1 - the message is the C's exact text,
;; and `view-mode` stays nil.
(test-equal "view-buffer does not use View mode in a special buffer"
  (list #f "Not using View mode because the major mode is special")
  (let ((b (temp-buffer "*view-special*" "hello\n")))
    (set-buffer b)
    (special-mode)
    (view-buffer b)
    (list (view-mode-variable) (frame-message (*current-frame*)))))

;; And `read-only-mode`'s second branch has the same guard
;; (`simple.el:11296`), so `view-read-only` does not drag View mode into
;; a special buffer. Emacs 31.1 answers `(t nil)` for the same steps.
(test-equal "read-only-mode does not enter View mode in a special buffer"
  (list #t #f)
  (let ((b (temp-buffer "*view-special-ro*" "hello\n")))
    (parameterize ((view-read-only #t))
      (set-buffer b)
      (special-mode)
      (read-only-mode 1)
      (list (buffer-read-only? b) (view-mode-variable)))))

;; `find-file-read-only` (`files.el:2152`) marks the buffer through
;; `read-only-mode`, not with `setq buffer-read-only`, so `view-read-only`
;; reaches it: Emacs 31.1 answers `(t t)` for the same steps.
(test-equal "find-file-read-only enters View mode with view-read-only on"
  (list #t #t)
  (parameterize ((view-read-only #t))
    (find-file-read-only file)
    (let ((answer (list (buffer-read-only? (current-buffer))
                        (view-mode-variable))))
      (View-exit)
      answer)))

(test-end "schemacs_editor_view")
