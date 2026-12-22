;; Tests for tranche 1 of `(schemacs vc ediff)': `ediff-files',
;; `ediff-buffers', the merge pair and `ediff-version'.
;;
;; Every expectation was measured on Emacs 31.1 with `(require 'ediff)'
;; in `emacs -Q --batch' first: the control buffer, the difference count,
;; the job name, the buffer A name (`find-file' renames it to the file's
;; basename), the merge buffer's name and modified state, the version
;; string and the same-file error.
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs vc ediff)
       ediff-files ediff-buffers ediff-merge-buffers ediff-version
       ediff-get-default-file-name ediff-regions-internal
       ediff-regions-wordwise ediff-regions-linewise
       ediff-windows-linewise ediff-windows-wordwise)
 (only (schemacs vc ediff-init) ediff-with-current-buffer ediff-buffer-A
       ediff-buffer-B ediff-buffer-C ediff-number-of-differences
       ediff-job-name ediff-merge-job-value ediff-word-mode
       ediff-narrow-bounds ediff-windows-job)
 (only (schemacs buffer) get-buffer-create current-buffer *current-buffer*
       buffer-name buffer-modified-p buffer-file-name
       set!buffer-file-name erase-buffer)
 (only (schemacs editfns) insert buffer-string goto-char
       point-min)
 (only (schemacs simple) set-mark)
 (only (schemacs files) with-temp-file insert-file-contents make-directory)
 (only (schemacs subr) error-message-string kbd)
 (only (schemacs fns) %length)
 (only (schemacs dispnew) current-display)
 (only (schemacs test-display) <test-display> test-display-script
       set!test-display-script)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* selected-window select-window set-window-buffer!)
 (only (schemacs window) split-window-vertically other-window)
 (only (oop goops) make))

(test-begin "schemacs_vc_ediff")

(define %dir "/tmp/schemacs-ediff-file/")
(define %display (make <test-display>))
(define %frame (new-frame (get-buffer-create "*Ediff*") 24 80))

(make-directory %dir #t)
(with-temp-file (string-append %dir "a.txt") (insert "aaa\nbbb\nccc\n"))
(with-temp-file (string-append %dir "b.txt") (insert "aaa\nXXX\nccc\n"))

(define (%with-editor thunk)
  (parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
                 (*echo-area-buffer* #f))
    (current-display %display)
    (thunk)))

;; `ediff-files' on the fixture: Emacs 31.1's own answers.
(define %files-state
  (%with-editor
   (lambda ()
     (let ((ctl (ediff-files (string-append %dir "a.txt")
                             (string-append %dir "b.txt"))))
       (ediff-with-current-buffer
           ctl
         (lambda ()
           (list (buffer-name ctl)
                 (ediff-number-of-differences)
                 (ediff-job-name)
                 (buffer-name (ediff-buffer-A)))))))))

(test-equal "ediff-files makes the control buffer and finds one difference"
  '("*Ediff Control Panel*" 1 ediff-files "a.txt")
  %files-state)

;; `ediff-buffers' on two scratch buffers of the same text.
(define %buffers-state
  (%with-editor
   (lambda ()
     (let ((ba (get-buffer-create "*Ediff A*"))
           (bb (get-buffer-create "*Ediff B*")))
       (parameterize ((*current-buffer* ba)) (insert "one\ntwo\n"))
       (parameterize ((*current-buffer* bb)) (insert "one\nTWO\n"))
       (let ((ctl (ediff-buffers ba bb)))
         (ediff-with-current-buffer
             ctl
           (lambda ()
             (list (ediff-number-of-differences) (ediff-job-name)))))))))

(test-equal "ediff-buffers compares two buffers"
  '(1 ediff-buffers)
  %buffers-state)

;; `ediff-merge-buffers': a merge job, its C buffer and the merged text.
(define %merge-state
  (%with-editor
   (lambda ()
     (let ((ba (get-buffer-create "*Merge A*"))
           (bb (get-buffer-create "*Merge B*")))
       (parameterize ((*current-buffer* ba)) (insert "aaa\nbbb\n"))
       (parameterize ((*current-buffer* bb)) (insert "aaa\nXXX\n"))
       (let ((ctl (ediff-merge-buffers ba bb)))
         (ediff-with-current-buffer
             ctl
           (lambda ()
             (list (buffer-name ctl)
                   (if (ediff-merge-job-value) #t #f)
                   (buffer-name (ediff-buffer-C))
                   (ediff-number-of-differences)
                   (buffer-modified-p (ediff-buffer-C))))))))))

(test-equal "ediff-merge-buffers makes the merge buffer modified"
  ;; The control buffer's number depends on the sessions still alive in
  ;; this process; the rest is Emacs's.
  '(#t #t "*ediff-merge*" 1 #t)
  (let ((st %merge-state))
    (list (let ((n (car st))) (and (>= (string-length n) 20) (string=? (substring n 0 20) "*Ediff Control Panel") #t))
          (list-ref st 1) (list-ref st 2) (list-ref st 3)
          (list-ref st 4))))

(test-equal "ediff-version is the version string"
  "Ediff 2.81.6"
  (ediff-version))

;; The same-file check is Emacs's own message.
(test-assert "comparing a file with itself signals"
  (guard (e (else (string=? (error-message-string e)
                            "Files A and B are the same")))
    (%with-editor
     (lambda ()
       (ediff-files (string-append %dir "a.txt")
                    (string-append %dir "a.txt"))))
    #f))

;; `ediff-get-default-file-name' answers the current buffer's file's
;; basename.
(test-equal "the default file name is the buffer file's basename"
  "a.txt"
  (parameterize ((*current-buffer* (get-buffer-create "*df*")))
    (set!buffer-file-name (current-buffer) (string-append %dir "a.txt"))
    (ediff-get-default-file-name)))

;; The region and window comparisons (`ediff.el:912'-`:1131').

(define (%with-new-buffer name text)
  (let ((b (get-buffer-create name)))
    (parameterize ((*current-buffer* b))
      (erase-buffer)
      (insert text))
    b))

(test-equal "ediff-regions-internal compares a pair of regions wordwise"
  '(1 ediff-regions-wordwise #t 2)
  (%with-editor
   (lambda ()
     (let ((ba (%with-new-buffer "*ediff-ri-word-A*"
                                 "alpha one\ntwo beta\nthree\ngamma four\n"))
           (bb (%with-new-buffer "*ediff-ri-word-B*"
                                 "alpha ONE\ntwo beta\nTHREE\ngamma four\n")))
       (let ((ctl (ediff-regions-internal
                   ba 1 14 bb 1 14 #f 'ediff-regions-wordwise 'word-mode #f)))
         (ediff-with-current-buffer
             ctl
           (lambda ()
             (list (ediff-number-of-differences)
                   (ediff-job-name)
                   (and (ediff-word-mode) #t)
                   (%length (ediff-narrow-bounds))))))))))

(test-equal "ediff-regions-internal linewise has no word mode"
  '(1 ediff-regions-linewise #f 2)
  (%with-editor
   (lambda ()
     (let ((ba (%with-new-buffer "*ediff-ri-line-A*"
                                 "alpha one\ntwo beta\nthree\ngamma four\n"))
           (bb (%with-new-buffer "*ediff-ri-line-B*"
                                 "alpha ONE\ntwo beta\nTHREE\ngamma four\n")))
       (let ((ctl (ediff-regions-internal
                   ba 1 14 bb 1 14 #f 'ediff-regions-linewise #f #f)))
         (ediff-with-current-buffer
             ctl
           (lambda ()
             (list (ediff-number-of-differences)
                   (ediff-job-name)
                   (and (ediff-word-mode) #t)
                   (%length (ediff-narrow-bounds))))))))))

(test-equal "ediff-regions-wordwise clones the buffers and compares their regions"
  '("*ediff-rw-A*-Region.A-" "*ediff-rw-B*-Region.B-"
    ediff-regions-wordwise 1)
  (%with-editor
   (lambda ()
     (let ((ba (%with-new-buffer "*ediff-rw-A*"
                                 "alpha one\ntwo beta\nthree\ngamma four\n"))
           (bb (%with-new-buffer "*ediff-rw-B*"
                                 "alpha ONE\ntwo beta\nTHREE\ngamma four\n")))
       (parameterize ((*current-buffer* ba))
         (goto-char 1)
         (set-mark 14))
       (parameterize ((*current-buffer* bb))
         (goto-char 1)
         (set-mark 14))
       (let ((f (new-frame (get-buffer-create "*Ediff Regions*") 24 80)))
         (parameterize ((*current-frame* f) (*frame-list* (list f))
                        (*current-buffer* ba))
           (set!test-display-script
            %display
            (list (vector-ref (kbd "C-M-c") 0)
                  (vector-ref (kbd "C-M-c") 0)))
           (let ((ctl (ediff-regions-wordwise ba bb)))
             (ediff-with-current-buffer
                 ctl
               (lambda ()
                 (list (buffer-name (ediff-buffer-A))
                       (buffer-name (ediff-buffer-B))
                       (ediff-job-name)
                       (ediff-number-of-differences)))))))))))

(test-equal "ediff-regions-linewise enlarges each region to whole lines"
  '("*ediff-rl-A*-Region.A-" "*ediff-rl-B*-Region.B-"
    ediff-regions-linewise #f 1)
  (%with-editor
   (lambda ()
     (let ((ba (%with-new-buffer "*ediff-rl-A*"
                                 "alpha one\ntwo beta\nthree\ngamma four\n"))
           (bb (%with-new-buffer "*ediff-rl-B*"
                                 "alpha ONE\ntwo beta\nTHREE\ngamma four\n")))
       (parameterize ((*current-buffer* ba))
         (goto-char 1)
         (set-mark 14))
       (parameterize ((*current-buffer* bb))
         (goto-char 1)
         (set-mark 14))
       (let ((f (new-frame (get-buffer-create "*Ediff Regions*") 24 80)))
         (parameterize ((*current-frame* f) (*frame-list* (list f))
                        (*current-buffer* ba))
           (set!test-display-script
            %display
            (list (vector-ref (kbd "C-M-c") 0)
                  (vector-ref (kbd "C-M-c") 0)))
           (let ((ctl (ediff-regions-linewise ba bb)))
             (ediff-with-current-buffer
                 ctl
               (lambda ()
                 (list (buffer-name (ediff-buffer-A))
                       (buffer-name (ediff-buffer-B))
                       (ediff-job-name)
                       (and (ediff-word-mode) #t)
                       (ediff-number-of-differences)))))))))))

(test-equal "ediff-windows-linewise compares the visible window regions"
  '("*ediff-w-A*-Window.A-" "*ediff-w-B*-Window.B-"
    ediff-windows-linewise #t 1)
  (%with-editor
   (lambda ()
     (let ((ba (%with-new-buffer "*ediff-w-A*"
                                 "first line\nsecond line\nthird line\n"))
           (bb (%with-new-buffer "*ediff-w-B*"
                                 "first line\nSECOND line\nthird line\n"))
           (f (new-frame (get-buffer-create "*Ediff Windows*") 24 80)))
       (parameterize ((*current-frame* f) (*frame-list* (list f))
                      (*echo-area-buffer* #f))
         (set-window-buffer! (selected-window) ba)
         (let ((wa (selected-window)) (wb #f))
           (split-window-vertically)
           (other-window 1)
           (set-window-buffer! (selected-window) bb)
           (set! wb (selected-window))
           (let ((ctl (ediff-windows-linewise #t wa wb)))
             (ediff-with-current-buffer
                 ctl
               (lambda ()
                 (list (buffer-name (ediff-buffer-A))
                       (buffer-name (ediff-buffer-B))
                       (ediff-job-name)
                       (and (ediff-windows-job) #t)
                       (ediff-number-of-differences)))))))))))

(test-end "schemacs_vc_ediff")
