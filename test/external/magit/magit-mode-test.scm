;; Tests for `(schemacs external magit magit-mode)' - the options, the
;; keymap and its menu, the mode, buffer naming and lookup, the
;; repository-local cache, the window-configuration and xref helpers and
;; the file-region line numbers.
;;
;; The process layer is the same seam `magit-git-test.scm' installs: a
;; `call-process` stand-in around a real temporary repository, because
;; `magit-toplevel` (and so buffer naming and lookup) runs git. The
;; values are git's and Emacs 31.1's; the shapes (`#t`/`#f`, `()` for
;; nil) are this tree's.
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (guile) basename string-drop-right)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs external magit magit-git)
       *magit-process-git-function*
       magit--git-executable magit-process-git-arguments
       magit-toplevel)
 (only (schemacs external magit magit-mode)
       magit-mode-map magit-mode-menu
       magit-mode-hook *magit-save-repository-buffers*
       magit-uniquify-buffer-names magit-buffer-name-format
       magit-refresh-verbose magit-setup-buffer-hook
       magit-pre-refresh-hook magit-display-buffer-function
       magit-display-buffer-traditional magit-mode-quit-window
       magit-bury-buffer-function magit-generate-buffer-name-function
       magit-generate-buffer-name-default-function
       magit-generate-new-buffer magit-get-mode-buffer
       magit-mode-get-buffers magit-buffer-revision magit--buffer-revision
       magit--buffer-file-name magit-buffer-file-name-value
       magit--default-directory magit-buffer-locked-p
       magit-repository-local-set magit-repository-local-get
       magit-repository-local-exists-p magit-repository-local-delete
       magit-repository-local-cache
       magit-file-region-line-numbers magit-xref-setup
       magit-save-window-configuration magit-previous-window-configuration
       *magit-inhibit-save-previous-winconf*
       magit-restore-window-configuration *magit-inhibit-refresh*
       magit-refresh magit-mode-bury-buffer)

 (only (schemacs callproc) call-process)
 (only (schemacs files) make-temp-file kill-buffer)
 (only (schemacs buffer)
       set-buffer-modified-p
       allocate-buffer *current-buffer* current-buffer buffer-name
       set!buffer-default-directory get-buffer-create
       buffer-local-value set-buffer-local-value! set!buffer-file-name
       with-current-buffer set!major-mode major-mode)
 (only (schemacs editfns) insert goto-char point point-min region-beginning
       region-end buffer-size)
 (only (schemacs simple) deactivate-mark set-mark)
 (only (schemacs keymap) lookup-key)
 (only (schemacs command) command-record-named)
 (only (schemacs subr) kbd)
 (only (schemacs custom) custom-variable-p)
 (only (schemacs help) help-xref-stack-item)
 (only (oop goops) make)
 (only (schemacs dispnew) current-display)
 (only (schemacs test-display) <test-display>)
 (only (schemacs frame) new-frame *current-frame* *default-frame-alist*
       selected-window frame-selected-window set-window-buffer! window-list
       window-buffer))

(define %repo (string-append (make-temp-file "magit-mode-test" #t) "/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

;; One commit so `magit-toplevel` has a repository to walk.
(parameterize ((*current-buffer* (allocate-buffer)))
  (set!buffer-default-directory (*current-buffer*) %repo)
  (sh "-c" "init.defaultBranch=main" "init" "-q")
  (call-with-output-file (string-append %repo "file.txt")
    (lambda (out) (display "one\n" out)))
  (sh "add" "file.txt")
  (sh "-c" "user.email=test@example.com" "-c" "user.name=Test"
      "commit" "-qm" "one"))

;; `magit-process-git`'s stand-in (`magit-process.el:522'), as in
;; `magit-git-test.scm`.
(define (test-process-git destination . args)
  (apply call-process
         (magit--git-executable) #f destination #f
         (magit-process-git-arguments args)))

(define (kill! b)
  (with-current-buffer b (set-buffer-modified-p #f))
  (kill-buffer b))

(define (in-repo thunk)
  (parameterize ((*current-buffer* (allocate-buffer))
                 (*magit-process-git-function* test-process-git))
    (set!buffer-default-directory (*current-buffer*) %repo)
    (thunk)))

(test-begin "schemacs_external_magit_mode")

;;----------------------------------------------------------------------
;; The options and their standards
;;----------------------------------------------------------------------
(test-equal "the buffer name format is Emacs's"
  "%x%M%v: %t%x" (magit-buffer-name-format))
(test-equal "uniquify is on by default" #t (magit-uniquify-buffer-names))
(test-equal "refresh is not verbose by default"
  #f (magit-refresh-verbose))
(test-equal "the buffer-save value is t (ask)"
  #t (*magit-save-repository-buffers*))
(test-assert "the mode hook is an empty list"
             (null? (magit-mode-hook)))
(test-assert "save-repository-buffers is a Custom variable"
             (custom-variable-p '*magit-save-repository-buffers*))

;;----------------------------------------------------------------------
;; The keymap and its menu
;;----------------------------------------------------------------------
(test-equal "q buries the buffer"
  'magit-mode-bury-buffer (lookup-key magit-mode-map (kbd "q")))
(test-equal "g refreshes"
  'magit-refresh (lookup-key magit-mode-map (kbd "g")))
(test-equal "RET visits the thing"
  'magit-visit-thing (lookup-key magit-mode-map (kbd "RET")))
(test-assert "the menu is a keymap" magit-mode-menu)

;;----------------------------------------------------------------------
;; Buffer naming, with the process seam installed
;;----------------------------------------------------------------------
(in-repo
 (lambda ()
   (test-equal "the default name in a repository"
     (string-append "magit: " (basename (string-drop-right %repo 1)))
     (magit-generate-buffer-name-default-function 'magit-status-mode))
   (parameterize ((magit-uniquify-buffer-names #f))
     (test-equal "without uniquify the full directory is used"
       (string-append "*magit: " %repo "*")
       (magit-generate-buffer-name-default-function 'magit-status-mode)))
   (let ((buffer (magit-generate-new-buffer 'magit-status-mode)))
     (test-equal "a generated buffer is named after the directory"
       (string-append "magit: " (basename (string-drop-right %repo 1)))
       (buffer-name buffer))
     (test-equal "and records its default-directory"
       (magit-toplevel)
       (with-current-buffer buffer (magit--default-directory)))
     (test-equal "and is not locked"
       #f (magit-buffer-locked-p))
     (kill! buffer))))

;; `magit-get-mode-buffer` finds a buffer by mode and repository.
(in-repo
 (lambda ()
   (let ((top (magit-toplevel))
         (b (get-buffer-create "*test magit-mode*")))
     (with-current-buffer b
       (set!major-mode 'magit-mode)
       (set-buffer-local-value! (current-buffer) 'magit--default-directory top))
     (test-equal "the mode buffer is found"
       #t (eq? b (magit-get-mode-buffer 'magit-mode)))
     (test-assert "the mode buffer list keeps it"
                  (pair? (memq b (magit-mode-get-buffers))))
     (set-buffer-local-value! b 'magit-buffer-locked-p #t)
     (test-equal "a locked buffer is not the unlocked one"
       #f (magit-get-mode-buffer 'magit-mode))
     (kill! b))))

;;----------------------------------------------------------------------
;; The local-variable functions and their Lisp-2 renames
;;----------------------------------------------------------------------
(let ((b (get-buffer-create "magit-local-vars")))
  (with-current-buffer b
    (set!buffer-file-name (current-buffer) "/tmp/x.txt")
    (test-equal "the file-name function falls back to buffer-file-name"
      "/tmp/x.txt" (magit--buffer-file-name))
    (set-buffer-local-value! (current-buffer)
                             'magit-buffer-file-name-value "/tmp/y.txt")
    (test-equal "and prefers the magit buffer file name"
      "/tmp/y.txt" (magit--buffer-file-name))
    (set-buffer-local-value! (current-buffer) 'magit-buffer-revision "HEAD")
    (test-equal "the revision function takes the slot"
      "HEAD" (magit--buffer-revision)))
  (kill! b))

;;----------------------------------------------------------------------
;; The repository-local cache
;;----------------------------------------------------------------------
(in-repo
 (lambda ()
   (test-equal "an absent key answers the default"
     'fallback (magit-repository-local-get 'nope 'fallback))
   (magit-repository-local-set 'answer 42)
   (test-equal "a set value is read back"
     42 (magit-repository-local-get 'answer))
   (test-assert "and exists"
                (pair? (magit-repository-local-exists-p 'answer)))
   (magit-repository-local-set 'answer 43)
   (test-equal "a second set updates the entry"
     43 (magit-repository-local-get 'answer))
   (magit-repository-local-delete 'answer)
   (test-equal "the delete removes the entry (assoc-delete-all splices)"
     'gone (magit-repository-local-get 'answer 'gone))
   (set! magit-repository-local-cache '())))

;;----------------------------------------------------------------------
;; The region's line numbers
;;----------------------------------------------------------------------
(let ((b (get-buffer-create "magit-line-numbers")))
  (with-current-buffer b
    (insert "one\ntwo\nthree\n")
    (set!buffer-file-name (current-buffer) "/tmp/region.txt")
    (goto-char (point-min))
    ;; A region from 1 to 9 (the start of "three"): lines 1 to 2.
    (set-mark 1)
    (goto-char 9)
    (test-equal "the region's first lines"
      '(1 2) (magit-file-region-line-numbers)))
  (kill! b))

;;----------------------------------------------------------------------
;; The xref stack
;;----------------------------------------------------------------------
(let ((b (get-buffer-create "magit-xref")))
  (with-current-buffer b
    (set!major-mode 'magit-log-mode)
    (magit-xref-setup magit-xref-setup '(a b))
    (test-equal "an xref stack item was recorded"
      'magit-xref-restore
      (car (help-xref-stack-item))))
  (kill! b))

;;----------------------------------------------------------------------
;; The window configuration helper
;;----------------------------------------------------------------------
;; The save branch of `magit-save-window-configuration` needs a window,
;; and this suite has no frame; the `unset` branch is the one that can be
;; driven here. (The frame-driven behaviour is `tty-editor-test`'s
; domain, where a frame exists.)
(parameterize ((*magit-inhibit-save-previous-winconf* 'unset))
  (let ((b (get-buffer-create "magit-winconf")))
    (with-current-buffer b
      (set!major-mode 'magit-status-mode)
      (set-buffer-local-value! (current-buffer)
                               'magit-previous-window-configuration 'stale)
      (magit-save-window-configuration)
      (test-equal "the unset sentinel clears a saved configuration"
        #f (magit-previous-window-configuration)))
    (kill! b)))

;;----------------------------------------------------------------------
;; Registration
;;----------------------------------------------------------------------
(test-assert "magit-refresh is a command"
             (command-record-named "magit-refresh"))
(test-assert "magit-mode-bury-buffer is a command"
             (command-record-named "magit-mode-bury-buffer"))
(test-assert "the display function standard is traditional"
             (eq? (magit-display-buffer-function)
                  magit-display-buffer-traditional))
(test-assert "the bury function standard is quit-window"
             (eq? (magit-bury-buffer-function) magit-mode-quit-window))

;;----------------------------------------------------------------------
;; `magit-display-buffer-traditional' judges the buffer it is given
;;
;; Emacs's test is `(derived-mode-p 'magit-mode)' for the *current*
;; buffer and `(memq (with-current-buffer buffer major-mode) ...)' for
;; the buffer being displayed (`magit-mode.el:731-742').  The port read
;; the current buffer's mode for both, so a diff buffer was judged by
;; whatever buffer point happened to be in.
;;
;; Measured on Emacs 31.1: from the status buffer, a diff buffer gets a
;; nil action - another window - and a magit-mode buffer that is not one
;; of the five gets `display-buffer-same-window'.  A nil action splits
;; the only window (`display-buffer-fallback-action'), which is the
;; "opens a window" Magit users see.
;;----------------------------------------------------------------------
(let ((display (make <test-display>)))
  (current-display display)
  (*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))
  (let ((frame (new-frame (get-buffer-create "mdt-cur") 24 80)))
    (parameterize ((*current-frame* frame))
      (let ((current (get-buffer-create "mdt-status"))
            (diff (get-buffer-create "mdt-diff")))
        (set!major-mode 'magit-mode current)
        (set!major-mode 'magit-diff-mode diff)
        (set-window-buffer! (selected-window) current)
        (with-current-buffer current
          (magit-display-buffer-traditional diff))
        (test-equal "a diff buffer from a magit buffer gets another window"
          '(2 #t #t)
          (list (length (window-list))
                (let loop ((ws (window-list)))
                  (cond ((null? ws) #f)
                        ((eq? diff (window-buffer (car ws))) #t)
                        (else (loop (cdr ws)))))
                (eq? current (window-buffer (selected-window)))))))
    (let ((frame (new-frame (get-buffer-create "mdt-cur2") 24 80)))
      (parameterize ((*current-frame* frame))
        (let ((current (get-buffer-create "mdt-status2"))
              (log (get-buffer-create "mdt-log")))
          (set!major-mode 'magit-mode current)
          (set!major-mode 'magit-mode log)
          (set-window-buffer! (selected-window) current)
          (with-current-buffer current
            (magit-display-buffer-traditional log))
          (test-equal "a magit-mode buffer gets the selected window"
            '(1 #t)
            (list (length (window-list))
                  (eq? log (window-buffer (selected-window))))))))))

(test-end "schemacs_external_magit_mode")
