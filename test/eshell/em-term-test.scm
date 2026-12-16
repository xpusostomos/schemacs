;; Tests for `(schemacs eshell em-term)': GNU Emacs's
;; `lisp/eshell/em-term.el'.  Expectations measured on Emacs 31.1 where
;; Emacs can be asked.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (oop goops) make)
        (only (schemacs test-display) <test-display>)
        (only (schemacs dispnew) current-display)
        (only (schemacs frame) new-frame *current-frame* *frame-list*
              *echo-area-buffer* frame-selected-window set-window-buffer!)
        (only (schemacs buffer) allocate-buffer set-buffer current-buffer
              *current-buffer* buffer-live-p get-buffer-create with-current-buffer
              buffer-local-value)
        (only (schemacs files) kill-buffer)
        (only (schemacs process) get-buffer-process delete-process kill-process
              process-status)
        (only (schemacs eshell esh-io) *eshell-current-handles*
              eshell-create-handles)
        (only (schemacs eshell esh-ext) eshell-interpreter-alist
              set!eshell-interpreter-alist)
        (only (schemacs eshell em-term)
              eshell-term-initialize eshell-visual-command-p eshell-exec-visual
              *eshell-visual-commands* *eshell-visual-subcommands*
              *eshell-visual-options* *eshell-term-name*
              *eshell-escape-control-x*
              *eshell-destroy-buffer-when-process-dies*
              eshell-term-load-hook *eshell-parent-buffer*
              eshell-parent-buffer set!eshell-parent-buffer)
        (only (schemacs term) term-mode term-term-name))

(test-begin "schemacs_eshell_em_term")

(test-equal "option defaults"
  (list '("vi" "vim" "nvim" "screen" "tmux" "top" "htop"
          "less" "more" "lynx" "links" "ncftp" "ncmpcpp"
          "mutt" "pine" "tin" "trn" "elm")
        '() '()
        "eterm-color" #t #f)
  (list (*eshell-visual-commands*) (*eshell-visual-subcommands*)
        (*eshell-visual-options*) (*eshell-term-name*)
        (*eshell-escape-control-x*)
        (*eshell-destroy-buffer-when-process-dies*)))

(test-equal "visual-command-p checks all handles and the command basename"
  (list #t #t #f)
  (parameterize ((*eshell-current-handles* (eshell-create-handles #t 'insert)))
    (map (lambda (x) (if x #t #f))
         (list (eshell-visual-command-p "vi" '())
               (eshell-visual-command-p "/usr/bin/vim" '("file"))
               (eshell-visual-command-p "ls" '())))))

(test-equal "visual-command-p respects the interactive handle"
  #f
  (parameterize ((*eshell-current-handles*
                  (eshell-create-handles (get-buffer-create " *term-out*")
                                         'insert)))
    (eshell-visual-command-p "vi" '())))

(test-equal "visual subcommands and options"
  (list #t #f #t #f)
  (parameterize ((*eshell-current-handles* (eshell-create-handles #t 'insert)))
    (parameterize ((*eshell-visual-subcommands* '(("git" "log" "diff")))
                   (*eshell-visual-options* '(("git" "--paginate"))))
      (map (lambda (x) (if x #t #f))
           (list (eshell-visual-command-p "git" '("log"))
                 (eshell-visual-command-p "git" '("status"))
                 (eshell-visual-command-p "git" '("status" "--paginate"))
                 (eshell-visual-command-p "git" '("status" "--no-pager")))))))

(test-equal "eshell-term-initialize installs the interpreter-alist entry"
  #t
  (let ((ed (allocate-buffer)))
    (with-current-buffer ed
      (set!eshell-interpreter-alist '())
      (eshell-term-initialize)
      (let ((entry (car (eshell-interpreter-alist))))
        (and (eq? (car entry) eshell-visual-command-p)
             (eq? (cdr entry) 'eshell-exec-visual))))))

(test-equal "parent-buffer is a buffer-local value with a parameter fallback"
  (list #t #t #t)
  (let ((a (allocate-buffer)) (b (allocate-buffer)) (fallback (allocate-buffer)))
    (parameterize ((*eshell-parent-buffer* fallback) (*current-buffer* #f))
      (let ((v1 (with-current-buffer a (eshell-parent-buffer))))
        (with-current-buffer a (set!eshell-parent-buffer b))
        (list (eq? v1 fallback)
              (eq? (with-current-buffer b (eshell-parent-buffer)) fallback)
              (eq? (with-current-buffer a (eshell-parent-buffer)) b))))))

(test-assert "eshell-exec-visual starts a term buffer in char mode"
  (let* ((td (make <test-display>)) (ed (allocate-buffer)))
    (parameterize ((current-display td))
      (let ((fr (new-frame ed 24 80)))
        (parameterize ((*current-frame* fr) (*frame-list* (list fr))
                       (*echo-area-buffer* #f) (*current-buffer* #f))
          (set-window-buffer! (frame-selected-window fr) ed)
          (set-buffer ed)
          (eshell-exec-visual "/bin/cat")
          (let* ((term-buf (current-buffer))
                 (proc (get-buffer-process term-buf)))
            (let ((res (and (eq? (buffer-local-value term-buf 'major-mode #f)
                                 'term-mode)
                            (eq? (eshell-parent-buffer) ed)
                            (string=? (term-term-name) (*eshell-term-name*))
                            proc
                            (eq? (process-status proc) 'run))))
              (when proc (kill-process proc))
              (when (buffer-live-p term-buf) (kill-buffer term-buf))
              res)))))))

(test-end)
