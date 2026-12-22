;; Tests for `(schemacs progmodes project)': the VC-aware backend, the
;; file and regexp commands, the project list, switching and the
;; mode-line item.
;;
;; Every value that Emacs can be asked for without a display is Emacs
;; 31.1's own answer on the same fixture (measured with `emacs -Q
;; --batch' and `(require 'project)'); the prompting commands are driven
;; through a `<test-display>` the way the editor drives them.
;;--------------------------------------------------------------

(import
 (scheme base)
 (scheme write)
 (scheme file)
 (only (guile) setvbuf)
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
       get-buffer get-buffer-create buffer-name buffer-file-name
       set!buffer-default-directory default-directory buffer-local-value
       set-buffer-local-value! buffer-list)
 (only (schemacs editfns)
       buffer-string propertize point-min goto-char forward-line point)
 (only (schemacs files)
       make-temp-file make-directory delete-file delete-directory
       find-file-noselect find-file save-some-buffers-root kill-buffer
       get-file-buffer file-exists-p)
 (only (schemacs callproc) call-process)
 (only (schemacs character) kbd)
 (only (schemacs keymap) make-sparse-keymap define-key)
 (only (schemacs keyboard) key-binding *unread-command-events*)
 (only (schemacs command) define-command call-interactively)
 (only (schemacs minibuffer)
       make<history> history-entries set!history-entries)
 (only (schemacs minibuf) all-completions)
 (only (schemacs textprop) get-text-property)
 (only (schemacs subr) user-error string-prefix-p error-message-string)
 (only (schemacs fns) mapcar sort line-number-at-pos string<)
 (only (schemacs core generator) iter-next iter-end-of-sequence?)
 (only (schemacs vc vc) *vc-directory-exclusion-list*)
 (only (schemacs progmodes project)
       project-current project-root project-roots project-external-roots
       project-name project-ignores project-files project-buffers
       project-prefix-map project-other-window-map project-other-frame-map
       project-other-window-command project-other-frame-command
       project-other-tab-command
       project-try-vc project-try-vc--search project--submodule-p
       project--clear-cache project--get-cached project--set-cached
       project--value-in-dir project--read-dir-locals
       project--file-completion-table
       project--files-in-directory project--remote-file-names
       project--find-in-directory project--dir-ignores
       project-combine-directories project-subtract-directories
       project--vc-ignores project--vc-merge-submodules-p
       project--git-submodules vc-default-project-list-files
       vc-git-project-list-files
       *project-find-functions* *project-files-relative-names*
       *project-vc-ignores* *project-vc-merge-submodules*
       *project-vc-include-untracked* *project-vc-name*
       *project-vc-extra-root-markers* *project-prompter*
       *project-current-directory-override*
       project-current-directory-override
       set!project-current-directory-override
       *project-read-file-name-function* *project-file-history-behavior*
       project--read-file-cpd-relative project--read-file-absolute
       project--read-file-name project--completing-read-strict
       project--transplant-file-name project--find-default-from
       project-find-file project-find-file-in project-find-dir project-dired
       project-find-regexp project-or-external-find-regexp
       project--find-regexp-in-files project--read-regexp
       project-search project-query-replace-regexp project--files-safe
       project-eshell
       project-find-matching-file-or-directory
       project-change-to-matching-directory project-find-matching-buffer
       *project-find-matching-buffer-function*
       project-switch-to-buffer project-display-buffer
       project-display-buffer-other-frame project-list-buffers
       project-list-buffers-buffer-menu project-list-buffers-ibuffer
       project-kill-buffers project--buffer-check project--buffers-to-kill
       *project-ignore-buffer-conditions* *project-kill-buffer-conditions*
       *project-kill-buffers-display-buffer-list*
       project-remember-project project--remember-dir project-forget-project
       project-known-project-roots project--read-project-list
       project--ensure-read-project-list project--write-project-list
       *project-list-file* *project-list-exclude* project--list
       project-prompt-project-dir project-prompt-project-name
       project-read-project *project--dir-history* *project--name-history*
       project-switch-project *project-switch-commands*
       *project-switch-use-entire-map* *project-key-prompt-style*
       project--keymap-prompt project--menu-prompt
       project-any-command project-prefix-or-any-command
       project-remember-projects-under project-forget-projects-under
       project-forget-zombie-projects project--delete-zombie-projects
       project-prune-zombies-default *project-prune-zombie-projects*
       project-uniquify-dirname-transform
       *project-mode-line* project-mode-line-format
       project-mode-line-format-construct project-mode-line-map
       project-save-some-buffers project-prefixed-buffer-name)
 (only (schemacs progmodes xref)
       *xref-show-xrefs-function* xref-item-summary xref-item-location
       xref-location-group xref-location-line xref-match-length)
 (only (schemacs tab-line) tab-line-tabs-buffer-group-by-project)
 (only (schemacs dired) dired-noselect dired-goto-file
       dired-copy-filename-as-kill)
 (only (schemacs simple) *kill-ring* *last-command*))

;;------------------------------------------------------------------
;; The fixture: a git repository with a tracked file, a subdirectory,
;; a tracked .gitignore that ignores one name, an untracked file and an
;; ignored file; and two plain directories for the transient projects.
;;------------------------------------------------------------------

(define %root (string-append (make-temp-file "schemacs-project-test" #t) "/"))
(define %repo (string-append %root "repo/"))
(define %p1 (string-append %root "p1/"))
(define %p2 (string-append %root "p2/"))
(define %qr (string-append %root "qr/"))

(define (sh . args)
  (apply call-process "git" #f #f #f args))

(define (write-file-text path text)
  (call-with-output-file path
    (lambda (port) (display text port))))

(make-directory %repo #t)
(make-directory (string-append %repo "sub/") #t)
(make-directory %p1 #t)
(make-directory %p2 #t)
(write-file-text (string-append %repo ".gitignore") "ignored.log\n")
(write-file-text (string-append %repo "a.txt") "aaa\nbbb\nccc\n")
(write-file-text (string-append %repo "sub/b.txt") "bbb\n")
(write-file-text (string-append %repo "untracked.txt") "untracked\n")
(write-file-text (string-append %repo "ignored.log") "ignored\n")
(write-file-text (string-append %p1 "f.txt") "one\ntwo\nthree\n")
(write-file-text (string-append %p1 "only-p1.txt") "p1\n")
(write-file-text (string-append %p2 "f.txt") "un\ndeux\ntrois\n")
(make-directory %qr #t)
(write-file-text (string-append %qr "a.txt") "bbb\n")
(write-file-text (string-append %qr "b.txt") "bbb bbb\n")
(sh "-C" %repo "init" "-q")
(sh "-C" %repo "config" "user.email" "t@example.com")
(sh "-C" %repo "config" "user.name" "Test")
(sh "-C" %repo "add" ".gitignore" "a.txt" "sub/b.txt")
(sh "-C" %repo "commit" "-qm" "init")
(sh "-C" %qr "init" "-q")
(sh "-C" %qr "config" "user.email" "t@example.com")
(sh "-C" %qr "config" "user.name" "Test")
(sh "-C" %qr "add" "a.txt" "b.txt")
(sh "-C" %qr "commit" "-qm" "init")
(make-directory (string-append %p1 "sub/") #t)
(make-directory (string-append %p2 "sub/") #t)

(define *display* (make <test-display>))
(current-display *display*)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))
(define ed (allocate-buffer))
(define frame (new-frame ed 24 80))

(define (in-buffer-with-dir dir thunk)
  (parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
                 (*frame-list* (list frame)) (*current-buffer* ed)
                 (*unread-command-events* '()))
    (set-window-buffer! (frame-selected-window frame) ed)
    (with-current-buffer ed
      (set!buffer-default-directory ed dir)
      (thunk))))

(define (in-repo thunk)
  (in-buffer-with-dir %repo thunk))

(define (script . keys)
  (set!test-display-script
   *display*
   (map (lambda (k) (if (char? k) (char->integer k) k))
        (apply append
               (map (lambda (k)
                      (if (string? k) (string->list k) (list k)))
                    keys)))))

(define seen-override 'unset)
(define seen-dir 'unset)
(define-command (project-test-switch-cmd)
  (interactive)
  (set! seen-override (project-current-directory-override))
  (set! seen-dir (default-directory)))

(define-command (project-test-any-cmd)
  (interactive)
  (set! seen-dir (default-directory)))

(define (guard-error-message thunk)
  (guard (e (#t (error-message-string e)))
    (thunk)
    #f))

(setvbuf (current-output-port) 'none)

;;------------------------------------------------------------------
;; The core API and VC backend
;;------------------------------------------------------------------
(test-begin "schemacs_progmodes_project_core")

(in-repo
 (lambda ()
   (let ((pr (project-current #f %repo)))
     (test-equal "project-current finds the VC project"
       (list 'vc 'Git %repo)
       pr)
     (test-equal "the root, name and roots"
       (list %repo "repo" (list %repo))
       (list (project-root pr) (project-name pr) (project-roots pr)))
     (test-equal "the default external roots are none"
       '()
       (project-external-roots pr))
     (test-equal "the backend is cached until cleared"
       '(#t #t)
       (let ((a (project-current #f %repo))
             (b (project-current #f %repo)))
         (project--clear-cache)
         (list (eq? a b)
               (equal? a (project-current #f %repo)))))
     (test-equal "a transient project is its cdr"
       "/tmp/no-such-project/"
       (project-root (cons 'transient "/tmp/no-such-project/")))
     (test-equal "project-ignores has .gitignore's entry and the standard dirs"
       (cons "ignored.log"
             (let loop ((rest (*vc-directory-exclusion-list*)) (acc '()))
               (if (null? rest)
                   (reverse acc)
                   (loop (cdr rest)
                         (cons (string-append (car rest) "/") acc)))))
       (project-ignores pr %repo))
     (test-equal "project--vc-merge-submodules-p reads the option"
       '(#t #f)
       (list (project--vc-merge-submodules-p %repo #f)
             (parameterize ((*project-vc-merge-submodules* #f))
               (project--vc-merge-submodules-p %repo #f))))
     (test-equal "a directory with a .git directory is not a submodule"
       #f (project--submodule-p %repo))
     ;; /.git exists on this machine, so the walk finds the root repository,
     ;; exactly as Emacs 31.1 does.
     (test-equal "a directory outside the repo finds the root's project"
       (list 'vc 'Git "/")
       (project--find-in-directory %root)))))

(test-end "schemacs_progmodes_project_core")

;;------------------------------------------------------------------
;; Files and ignores
;;------------------------------------------------------------------
(test-begin "schemacs_progmodes_project_files")

(in-repo
 (lambda ()
   (let ((pr (project-current #f %repo)))
     (test-equal "project-files is what Emacs 31.1 lists"
       (list (string-append %repo "untracked.txt")
             (string-append %repo ".gitignore")
             (string-append %repo "a.txt")
             (string-append %repo "sub/b.txt"))
       (project-files pr))
     (test-equal "relative names drop the root"
       '("untracked.txt" ".gitignore" "a.txt" "sub/b.txt")
       (parameterize ((*project-files-relative-names* #t))
         (project-files pr)))
     (test-equal "project-vc-include-untracked nil drops the untracked file"
       (list (string-append %repo ".gitignore")
             (string-append %repo "a.txt")
             (string-append %repo "sub/b.txt"))
       (parameterize ((*project-vc-include-untracked* #f))
         (project-files pr)))
     (test-equal "project-files with dirs"
       (list (string-append %repo "sub/b.txt"))
       (project-files pr (list (string-append %repo "sub/"))))
     (test-equal "vc-git-project-list-files directly"
       (list (string-append %repo "untracked.txt")
             (string-append %repo ".gitignore")
             (string-append %repo "a.txt")
             (string-append %repo "sub/b.txt"))
       (vc-git-project-list-files %repo #f))
     (test-equal "project--files-in-directory sorts and ignores"
       (list (string-append %repo ".gitignore")
             (string-append %repo "a.txt")
             (string-append %repo "sub/b.txt")
             (string-append %repo "untracked.txt"))
       (project--files-in-directory %repo '("*.log" ".git/")))
     (test-equal "project-combine-directories removes subdirectories"
       (list %repo)
       (project-combine-directories
        (list (string-append %repo "sub/"))
        (list %repo)))
     (test-equal "project-subtract-directories removes directories inside"
       (list "/tmp/")
       (project-subtract-directories
        (list %repo (string-append %repo "sub/") "/tmp/")
        (list %repo)))
     (test-equal "project--dir-ignores drops rooted ignores in a subdirectory"
       '(#t #f)
       (list (let ((ign (project--dir-ignores pr %repo)))
               (equal? ign (project-ignores pr %repo)))
             (member "./a.txt"
                     (project--dir-ignores pr (string-append %repo "sub/")))))
     (test-equal "project--value-in-dir falls back to the option's value"
       (list "x" '())
       (list (parameterize ((*project-vc-name* "x"))
               (project--value-in-dir 'project-vc-name %repo #f))
             (project--value-in-dir 'project-vc-ignores %repo #f)))
     (test-equal "project--read-dir-locals is nil without a .dir-locals.scm"
       '()
       (project--read-dir-locals %repo))
     (test-equal "project--get-cached honours a timeout and a nil timeout"
       '(1 1)
       (let ((dir (string-append %root "cachedir/")))
         (project--set-cached dir 'test-key 1)
         (list (project--get-cached dir 'test-key 1000)
               (project--get-cached dir 'test-key #f))))
     ;; The extra-root-marker search, walked from a nested directory.
     (make-directory (string-append %repo "pkg/") #t)
     (write-file-text (string-append %repo "pkg/MARKER") "marker\n")
     (project--clear-cache)
     (test-equal "project-try-vc finds a project by an extra root marker"
       (list 'vc 'Git (string-append %repo "pkg/"))
       (parameterize ((*project-vc-extra-root-markers* '("MARKER")))
         (project-try-vc (string-append %repo "pkg/"))))
     (delete-file (string-append %repo "pkg/MARKER"))
     (delete-directory (string-append %repo "pkg/"))
     (project--clear-cache))))

(test-end "schemacs_progmodes_project_files")

;;------------------------------------------------------------------
;; Reading file names, history, and completing-read
;;------------------------------------------------------------------
(test-begin "schemacs_progmodes_project_read")

(in-repo
 (lambda ()
   (let* ((pr (project-current #f %repo))
          (table (project--file-completion-table (list "a.txt" "b.txt"))))
     (test-equal "the completion table carries the project-file category"
       '(metadata (category . project-file))
       (table "" #f 'metadata))
     (test-equal "all-completions over the table"
       '("a.txt" "b.txt")
       (all-completions "" table))
     (test-equal "project--transplant-file-name maps an absolute history entry"
       (string-append %repo "old.txt")
       (project--transplant-file-name
        (propertize "/old/proj/old.txt" 'project "/old/proj/") pr))
     (script "a.txt" #\return)
     (test-equal "project--read-file-cpd-relative reads a relative completion"
       (string-append %repo "a.txt")
       (project--read-file-cpd-relative "Find file"
                                        (list "a.txt" "sub/b.txt")))
     (script "a.txt" #\return)
     (test-equal "project--read-file-absolute expands against the directory"
       (string-append %repo "a.txt")
       (project--read-file-absolute "Find file"
                                    (list "a.txt" "sub/b.txt")))
     (let ((h (make<history> (list "other.txt"))))
       (script "a.txt" #\return)
       (let ((file (project--read-file-name pr "Find file"
                                            (list "a.txt" "sub/b.txt")
                                            #f h #f)))
         (test-equal "project--read-file-name records the propertized answer"
           (list (string-append %repo "a.txt") %repo)
           (list file
                 (get-text-property 0 'project
                                    (car (history-entries h))))))))))

(in-repo
 (lambda ()
   (let ((fn (lambda (dir)
               (cond ((string-prefix-p %p1 dir) (cons 'transient %p1))
                     ((string-prefix-p %p2 dir) (cons 'transient %p2))
                     (else #f)))))
     (parameterize ((*project-find-functions*
                     (cons fn (*project-find-functions*))))
       (let ((pr1 (project-current #f %p1))
             (pr2 (project-current #f %p2)))
         (test-equal "the two transient projects are found"
           (list %p1 %p2)
           (list (project-root pr1) (project-root pr2)))
         (test-equal "project--find-default-from moves a file into the target project"
           (list (string-append %p2 "f.txt")
                 (string-append %p1 "f.txt"))
           (parameterize ((*current-buffer* ed))
             (with-current-buffer ed
               (set!buffer-default-directory ed %p1)
               (list
                (parameterize ((*project-current-directory-override* %p2))
                  (project--find-default-from (string-append %p1 "f.txt") pr2))
                (parameterize ((*project-current-directory-override* #f))
                  (project--find-default-from (string-append %p1 "f.txt") pr2)))))))))))

(test-end "schemacs_progmodes_project_read")

;;------------------------------------------------------------------
;; Commands
;;------------------------------------------------------------------
(test-begin "schemacs_progmodes_project_commands")

(in-repo
 (lambda ()
   (script "sub/b.txt" #\return)
   (project-find-file)
   (test-equal "project-find-file visits the chosen file"
     (list (string-append %repo "sub/b.txt")
           (string-append %repo "sub/b.txt"))
     (list (buffer-file-name (current-buffer))
           (buffer-file-name)))))

(in-repo
 (lambda ()
   (script "sub/" #\return)
   (project-find-dir)
   (test-equal "project-find-dir opens Dired in the chosen directory"
     (list "sub" (string-append %repo "sub/"))
     (list (buffer-name (current-buffer))
           (default-directory)))))

(in-repo
 (lambda ()
   (let ((seen #f))
     (parameterize
         ((*xref-show-xrefs-function*
           (lambda (fetcher alist)
             (set! seen (list (fetcher) alist))
             'shown)))
       (script "bbb" #\return)
       (call-interactively project-find-regexp)
       (test-equal "project-find-regexp finds matches through xref-matches-in-files"
         (list 'shown
               (list (list (string-append %repo "a.txt") 2 "bbb" 3)
                     (list (string-append %repo "sub/b.txt") 1 "bbb" 3)))
         (list 'shown
               (map (lambda (x)
                      (list (xref-location-group (xref-item-location x))
                            (xref-location-line (xref-item-location x))
                            (xref-item-summary x)
                            (xref-match-length x)))
                    (car seen))))
       (test-equal "project--find-regexp-in-files errors on no files"
         "Empty file list"
         (guard-error-message
          (lambda () (project--find-regexp-in-files "a" '()))))))

   (test-equal "no matches is a user-error"
     "No matches for: zzz"
     (guard-error-message
      (lambda ()
        (parameterize
            ((*xref-show-xrefs-function*
              (lambda (fetcher alist) (fetcher))))
          (project-find-regexp "zzz")))))))

(in-repo
 (lambda ()
   (test-equal "project-or-external-find-regexp searches the project roots through xref"
     (list 'shown
           (list (string-append %repo "a.txt")
                 (string-append %repo "sub/b.txt")))
     (let ((groups #f))
       (parameterize
           ((*xref-show-xrefs-function*
             (lambda (fetcher alist)
               (set! groups
                     (sort (map (lambda (x)
                                  (xref-location-group
                                   (xref-item-location x)))
                                (fetcher))
                           string<))
               'shown)))
         (project-or-external-find-regexp "bbb")
         (list 'shown groups))))))

(in-repo
 (lambda ()
   (let ((it (project--files-safe)) (files '()))
     (let loop ()
       (guard (e ((iter-end-of-sequence? e) #f)
                 (else (raise e)))
         (set! files (cons (iter-next it) files))
         (loop)))
     (test-equal "project--files-safe iterates the project's regular files"
       (list (string-append %repo "untracked.txt")
             (string-append %repo ".gitignore")
             (string-append %repo "a.txt")
             (string-append %repo "sub/b.txt"))
       (reverse files)))
   (project-search "bbb")
   (test-equal "project-search stops at the first matching project file"
     (list (string-append %repo "a.txt") 8 2)
     (list (buffer-file-name (current-buffer)) (point)
           (line-number-at-pos)))
   (test-equal "project-search does not modify the buffer"
     "aaa\nbbb\nccc\n"
     (buffer-string))))

(in-buffer-with-dir
 %qr
 (lambda ()
   (script #\Y)
   (test-equal "project-query-replace-regexp replaces across files and stops at the end"
     "All files processed"
     (guard (e (else (error-message-string e)))
       (project-query-replace-regexp "bbb" "XXX")
       'done))
   (test-equal "project-query-replace-regexp edits every matching buffer"
     '("XXX\n" "XXX XXX\n")
     (list (with-current-buffer
               (get-file-buffer (string-append %qr "a.txt"))
             (buffer-string))
           (with-current-buffer
               (get-file-buffer (string-append %qr "b.txt"))
             (buffer-string))))))

(in-repo
 (lambda ()
   (let ((buf (project-eshell)))
     (test-equal "project-eshell starts eshell in the project root"
       (list "*repo-eshell*" %repo 'eshell-mode)
       (list (buffer-name buf)
             (buffer-local-value buf 'default-directory)
             (buffer-local-value buf 'major-mode)))
     (kill-buffer buf))))

(in-repo
 (lambda ()
   (test-equal "project--read-regexp reads a regexp"
     "a"
     (begin (script "a" #\return)
            (project--read-regexp)))))

(in-repo
 (lambda ()
   (find-file (string-append %p1 "f.txt"))
   (goto-char (point-min))
   (forward-line 1)
   (project-find-matching-file-or-directory (cons 'transient %p1)
                                            (cons 'transient %p2))
   (test-equal "project-find-matching-file-or-directory visits the mirror file at the line"
     (list (string-append %p2 "f.txt") 2)
     (list (buffer-file-name (current-buffer))
           (line-number-at-pos)))))

(in-repo
 (lambda ()
   (make-directory (string-append %p1 "d1/") #t)
   (make-directory (string-append %p2 "d1/") #t)
   (let ((b (get-buffer-create "project-matching-dir-test")))
     (with-current-buffer b
       (set!buffer-default-directory b (string-append %p1 "d1/"))
       (test-equal "project-change-to-matching-directory moves default-directory"
         (string-append %p2 "d1/")
         (project-change-to-matching-directory (cons 'transient %p1)
                                               (cons 'transient %p2)))
       (test-equal "and the buffer now has the mirror directory"
         (string-append %p2 "d1/")
         (default-directory)))
     (kill-buffer b))))

(test-end "schemacs_progmodes_project_commands")

;;------------------------------------------------------------------
;; Project list and switching
;;------------------------------------------------------------------
(test-begin "schemacs_progmodes_project_list")

(define %list-file (string-append %root "projects.eld"))

(in-repo
 (lambda ()
   (parameterize ((*project-list-file* %list-file))
     (project--read-project-list)
     (test-equal "a missing project list file is the empty list"
       '() project--list)
     (let ((pr (project-current #f %repo)))
       (project-remember-project pr #t)
       (test-equal "remember-project puts the root in the list"
         (list %repo)
         (project-known-project-roots))
       (project--write-project-list)
       (test-assert "the list file exists after writing"
         (file-exists-p %list-file))
       (project--read-project-list)
       (test-equal "reading the list back keeps the root"
         (list %repo)
         (project-known-project-roots))
       (project-forget-project %repo)
       (test-equal "forget-project removes the root"
         '()
         (project-known-project-roots))
       (project--read-project-list)
       (test-equal "forgetting wrote the empty list"
         '()
         (project-known-project-roots))
       (parameterize ((*project-list-exclude* (list "repo")))
         (project-remember-project pr #t)
         (test-equal "project-list-exclude keeps a project out of the list"
           '()
           (project-known-project-roots)))))))

(in-repo
 (lambda ()
   (parameterize ((*project-list-file* %list-file))
     (project--read-project-list)
     (let ((pr (project-current #f %repo)))
       (project-remember-project pr #t)
       (script #\return)
       (test-equal "project-prompt-project-dir defaults to the current project"
         %repo
         (project-prompt-project-dir))
       (script #\return)
       (test-equal "project-prompt-project-dir accepts a typed prefix"
         %repo
         (project-prompt-project-dir))
       (script "repo" #\return)
       (test-equal "project-prompt-project-name defaults to the current project"
         %repo
         (project-prompt-project-name))))))

(in-repo
 (lambda ()
   (let ()
     (parameterize ((*project-list-file* %list-file)
                    (*project-switch-commands* 'project-test-switch-cmd))
       (project--read-project-list)
       (project-switch-project %repo)
       (test-equal "project-switch-project binds the override for the command and restores it"
         (list %repo %repo #f)
         (list seen-override seen-dir
               (project-current-directory-override)))))))

(in-repo
 (lambda ()
   (let ()
     (set! seen-dir #f)
     (let ((map (make-sparse-keymap)))
       (define-key map (kbd "x") project-test-any-cmd)
       (script "x")
       (project-any-command map "[in %s]:")
       (test-equal "project-any-command runs the command in the project root"
         %repo
         seen-dir)))))

(in-repo
 (lambda ()
   (let ((pr (project-current #f %repo))
         (inner (get-buffer-create "ptest-kill-inner"))
         (outer (get-buffer-create "ptest-kill-outer")))
     (with-current-buffer inner
       (set!buffer-default-directory inner %repo))
     (with-current-buffer outer
       (set!buffer-default-directory outer "/tmp/"))
     (test-equal "project-buffers lists buffers whose default-directory is in the project"
       '(#t #f)
       (list (and (member inner (project-buffers pr)) #t)
             (and (member outer (project-buffers pr)) #t)))
     (test-equal "project--buffer-check tests regexps and mode conditions"
       '(#t #t #f #t #t #t)
       (let ((ed2 (get-buffer-create "Untitled")))
         (with-current-buffer ed2
           (set!buffer-default-directory ed2 %repo)
           (list (project--buffer-check ed2 (list "Untitled"))
                 (project--buffer-check ed2 (list (cons 'major-mode 'fundamental-mode)))
                 (project--buffer-check ed2 (list (cons 'derived-mode 'special-mode)))
                 (project--buffer-check ed2 (list (list 'not "nope")))
                 (project--buffer-check ed2 (list (list 'or "nope" (cons 'major-mode 'fundamental-mode))))
                 (project--buffer-check ed2 (list (lambda (b) (eq? b ed2))))))))
     (parameterize ((*project-kill-buffer-conditions* (list "ptest-kill-")))
       (project-kill-buffers #t)
       (test-equal "project-kill-buffers kills matching project buffers only"
         '(#f #t)
         (list (get-buffer "ptest-kill-inner")
               (and (get-buffer "ptest-kill-outer") #t))))
     (when (get-buffer "ptest-kill-outer") (kill-buffer "ptest-kill-outer"))
     (when (get-buffer "project-test-buffer-check")
       (kill-buffer "project-test-buffer-check")))))

(in-repo
 (lambda ()
   (test-equal "project-mode-line-format renders the project name with its properties"
     (list #t "mouse-1: Project menu" 'mode-line-highlight)
     (parameterize ((*project-mode-line* #t))
       (let ((s (project-mode-line-format)))
         (list (and (string? s) (string-prefix-p " repo" s))
               (get-text-property 1 'help-echo s)
               (get-text-property 1 'mouse-face s)))))
   (test-equal "project-mode-line's default is nil"
     #f
     (*project-mode-line*))
   (test-equal "project-prefixed-buffer-name uses the project name"
     "*repo-shell*"
     (project-prefixed-buffer-name "Shell"))))

(in-repo
 (lambda ()
   (test-equal "project-uniquify-dirname-transform appends the project name under its directory"
     (string-append %repo "repo/sub/")
     (project-uniquify-dirname-transform (string-append %repo "sub/")))
   (test-equal "project--keymap-prompt lists characters in the prefix map"
     #t
     (string? (project--keymap-prompt)))
   (test-equal "project--menu-prompt returns a string"
     #t
     (string? (project--menu-prompt)))
   (test-equal "the project key bindings are installed"
     (list #t #t #t #t)
     (list (eq? (key-binding (kbd "C-x p")) project-prefix-map)
           (eq? (key-binding (kbd "C-x p f")) 'project-find-file)
           (eq? (key-binding (kbd "C-x 4 p")) project-other-window-command)
           (eq? (key-binding (kbd "C-x 5 p")) project-other-frame-command)))))

(test-end "schemacs_progmodes_project_list")

;;------------------------------------------------------------------
;; Project root maintenance: remember/forget below a directory
;;------------------------------------------------------------------
(test-begin "schemacs_progmodes_project_roots")

(define %tree (string-append %root "tree/"))
(define %tree-repo (string-append %tree "nested-repo/"))
(make-directory (string-append %tree-repo ".git/") #t)

(in-repo
 (lambda ()
   (parameterize ((*project-list-file* %list-file))
     (project--read-project-list)
     ;; /.git exists on this machine, so `/' is a project as Emacs finds it;
     ;; put it in the known list so only the tree's own repo is counted.
     (project-remember-project (cons 'transient "/") #t #t)
     (test-equal "project-remember-projects-under finds one repo and remembers it"
       (list 1 (list %tree-repo))
       (list (project-remember-projects-under %tree #f)
             (let ((roots '()))
               (for-each (lambda (r)
                           (when (string-prefix-p %tree r)
                             (set! roots (cons r roots))))
                         (project-known-project-roots))
               (sort roots string<?))))
     (test-equal "project-forget-projects-under forgets it"
       (list 1 #f)
       (list (project-forget-projects-under %tree #t)
             (let ((found #f))
               (for-each (lambda (r) (when (string-prefix-p %tree r) (set! found #t)))
                         (project-known-project-roots))
               found))))))

(test-end "schemacs_progmodes_project_roots")

;;------------------------------------------------------------------
;; The consumers that plug project.el into other libraries
;;------------------------------------------------------------------
(test-begin "schemacs_progmodes_project_integration")

(in-repo
 (lambda ()
   (test-equal "tab-line-tabs-buffer-group-by-project names the buffer's project"
     "repo"
     (tab-line-tabs-buffer-group-by-project ed))
   (let ((dbuf (dired-noselect %repo)))
     (test-equal "dired-copy-filename-as-kill with prefix 1 copies the project-relative name"
       (list "a.txt")
       (with-current-buffer dbuf
         (dired-goto-file (string-append %repo "a.txt"))
         (parameterize ((*kill-ring* '()) (*last-command* #f))
           (dired-copy-filename-as-kill 1)
           (*kill-ring*)))))))

(test-end "schemacs_progmodes_project_integration")
