(define-library (schemacs external magit magit-patch)
  ;; GNU Magit's `lisp/magit-patch.el' (Magit 4.7.2), ported whole.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **Named gap**: `magit-request-pull' opens a mail buffer with
  ;; `compose-mail' and `message-goto-body' (`message.el'), neither of
  ;; which is ported; it signals by name.
  (export *magit-patch-save-arguments*
          magit-patch magit-patch-create magit-format-patch:--in-reply-to
          magit-format-patch:--thread magit-format-patch:--base
          magit-format-patch:--reroll-count magit-format-patch:--interdiff
          magit-format-patch:--range-diff magit-format-patch:--subject-prefix
          magit-format-patch:--cover-from-description magit-format-patch:--notes
          magit-format-patch:--from magit-format-patch:--to
          magit-format-patch:--cc magit-format-patch:--output-directory
          magit-format-patch-select-thread-style
          magit-format-patch-select-base
          magit-format-patch-select-range-diff
          magit-format-patch-select-description-mode
          magit-patch-apply magit-patch-save magit-request-pull)

  (import
    (scheme base)
    (only (guile) make-parameter)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let))
    (schemacs external llama llama)
    (only (schemacs custom) define-custom)
    (only (schemacs core derived) derived-mode-p)
    (only (schemacs core cl-seq) cl-set-difference)
    (only (schemacs core seq) seq-filter)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs subr) user-error car-safe last)
    (only (schemacs fns) length> string-search concat)
    (only (schemacs data) stringp)
    (only (schemacs search) save-match-data)
    (only (schemacs editfns) format)
    (only (schemacs files) with-temp-file file-relative-name
          expand-file-name find-file read-file-name)
    (only (schemacs transient) transient-args transient-arg-value
          transient-current-command transient-setup
          transient-read-number-N+ transient-read-existing-directory
          transient-define-prefix transient-define-argument)
    (only (schemacs external magit magit-base) magit-completing-read
          magit-read-char-case)
    (only (schemacs external magit magit-git)
          magit-get magit-toplevel magit-list-refnames
          magit-read-range-or-commit magit-read-branch-or-commit
          magit-read-remote magit-get-upstream-branch magit-git-insert
          magit-file-at-point magit-convert-filename-for-git)
    (only (schemacs external magit magit-process) magit-run-git)
    (only (schemacs external magit magit-section) magit-region-values)
    (only (schemacs external magit magit-mode) magit-refresh)
    (only (schemacs external magit magit-diff)
          magit-diff:-U magit-diff:-M magit-diff:-C
          magit-diff:--diff-algorithm magit:--
          magit-buffer-diff-range magit-buffer-diff-typearg
          magit-buffer-diff-args magit-buffer-diff-files)
    (only (schemacs external magit magit-notes) magit-notes-read-ref)
    (only (schemacs external magit magit-transient)
          magit-transient-read-revision magit-transient-read-person))

  (begin

    ;;----------------------------------------------------------------
    ;; Options - `:35-53'
    ;;----------------------------------------------------------------

    (define-custom *magit-patch-save-arguments* '(exclude "--stat")
      "Control arguments used by the command `magit-patch-save'."
      :type '(choice (const :tag "Use buffer arguments" buffer)
                     (cons :tag "Use buffer arguments except"
                           (const :format "" exclude)
                           (repeat :format "%v%i\n"
                                   (string :tag "Argument")))
                     (repeat :tag "Use constant arguments"
                             (string :tag "Argument"))))

    ;;----------------------------------------------------------------
    ;; Commands - `:55-349'
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-patch ()
      "Create or apply patches."
      #("Actions"
        #(("c"  "Create patches"     magit-patch-create)
          ("w"  "Apply patches"      magit-am))
        #(("a"  "Apply plain patch"  magit-patch-apply)
          ("s"  "Save diff as patch" magit-patch-save))
        #(("r"  "Request pull"       magit-request-pull))))

    (transient-define-prefix magit-patch-create (range args files)
      "Create patches for the commits in RANGE."
      :man-page "git-format-patch"
      :incompatible '(("--subject-prefix=" "--rfc"))
      #("Mail arguments"
        (6 magit-format-patch:--in-reply-to)
        (6 magit-format-patch:--thread)
        (6 magit-format-patch:--from)
        (6 magit-format-patch:--to)
        (6 magit-format-patch:--cc))
      #("Patch arguments"
        (magit-format-patch:--base)
        (magit-format-patch:--reroll-count)
        (5 magit-format-patch:--interdiff)
        (magit-format-patch:--range-diff)
        (magit-format-patch:--subject-prefix)
        ("C-m r  " "RFC subject prefix" "--rfc")
        ("C-m l  " "Add cover letter" "--cover-letter")
        (5 magit-format-patch:--cover-from-description)
        (5 magit-format-patch:--notes)
        (magit-format-patch:--output-directory))
      #("Diff arguments"
        (magit-diff:-U)
        (magit-diff:-M)
        (magit-diff:-C)
        (magit-diff:--diff-algorithm)
        (magit:--)
        (7 "-b" "Ignore whitespace changes" ("-b" "--ignore-space-change"))
        (7 "-w" "Ignore all whitespace"     ("-w" "--ignore-all-space")))
      #("Actions"
        ("c" "Create patches" magit-patch-create))
      (interactive
       (if (not (eq? transient-current-command 'magit-patch-create))
           (list #f #f #f)
           (cons (cond-let
                   (#(revs (magit-region-values 'commit))
                    (if (length> revs 1)
                        (concat (car (last revs)) "^.." (car revs))
                        (format "%s^..%s" (car revs) (car revs))))
                   (#(range (magit-read-range-or-commit
                             "Create patches for range or commit"))
                    (if (string-search ".." range)
                        range
                        (format "%s^..%s" range range))))
                 (let ((args (transient-args 'magit-patch-create)))
                   (list (seq-filter stringp args)
                         (let ((cell (assoc "--" args))) (and cell (cdr cell))))))))
      (if (not range)
          (transient-setup 'magit-patch-create)
          (begin
            (magit-run-git "format-patch" range args "--" files)
            (when (member "--cover-letter" args)
              (save-match-data
                (find-file
                 (expand-file-name
                  (concat (and$ (transient-arg-value "--reroll-count=" args)
                                (format "v%s-" $))
                          "0000-cover-letter.patch")
                  (let ((topdir (magit-toplevel)))
                    (if-let ((dir (transient-arg-value "--output-directory=" args)))
                        (expand-file-name dir topdir)
                        topdir)))))))))

    ;; **Placement**: the readers sit above the arguments that name
    ;; them in `:reader' slots - a symbol's value is the procedure here
    ;; and must exist when the macro form runs.
(define (magit-format-patch-select-thread-style . _ignore)
      (magit-read-char-case "Thread style " #t
        (#\d "[d]eep" "deep")
        (#\s "[s]hallow" "shallow")))

    (define (magit-format-patch-select-base prompt initial-input history)
      (magit-completing-read prompt (cons "auto" (magit-list-refnames))
                             #f 'any initial-input history "auto"))

    (define (magit-format-patch-select-range-diff prompt _initial-input _history)
      (magit-read-range-or-commit prompt))

    (define (magit-format-patch-select-description-mode . _ignore)
      (magit-read-char-case "Use description as " #t
        (#\m "[m]essage" "message")
        (#\s "[s]ubject" "subject")
        (#\a "[a]uto"    "auto")
        (#\n "[n]othing" "none")))

        (transient-define-argument magit-format-patch:--in-reply-to ()
      :description "In reply to"
      :class 'transient-option
      :key "C-m C-r"
      :argument "--in-reply-to=")

    (transient-define-argument magit-format-patch:--thread ()
      :description "Thread style"
      :class 'transient-option
      :key "C-m s  "
      :argument "--thread="
      :reader magit-format-patch-select-thread-style)

    (transient-define-argument magit-format-patch:--base ()
      :description "Insert base commit"
      :class 'transient-option
      :key "C-m b  "
      :argument "--base="
      :reader magit-format-patch-select-base)

    (transient-define-argument magit-format-patch:--reroll-count ()
      :description "Reroll count"
      :class 'transient-option
      :key "C-m v  "
      :shortarg "-v"
      :argument "--reroll-count="
      :reader transient-read-number-N+)

    (transient-define-argument magit-format-patch:--interdiff ()
      :description "Insert interdiff"
      :class 'transient-option
      :key "C-m d i"
      :argument "--interdiff="
      :reader magit-transient-read-revision)

    (transient-define-argument magit-format-patch:--range-diff ()
      :description "Insert range-diff"
      :class 'transient-option
      :key "C-m d r"
      :argument "--range-diff="
      :reader magit-format-patch-select-range-diff)

    (transient-define-argument magit-format-patch:--subject-prefix ()
      :description "Subject Prefix"
      :class 'transient-option
      :key "C-m p  "
      :argument "--subject-prefix=")

    (transient-define-argument magit-format-patch:--cover-from-description ()
      :description "Use branch description"
      :class 'transient-option
      :key "C-m D  "
      :argument "--cover-from-description="
      :reader magit-format-patch-select-description-mode)

    (transient-define-argument magit-format-patch:--notes ()
      :description "Insert commentary from notes"
      :class 'transient-option
      :key "C-m n  "
      :argument "--notes="
      :reader magit-notes-read-ref)

    (transient-define-argument magit-format-patch:--from ()
      :description "From"
      :class 'transient-option
      :key "C-m C-f"
      :argument "--from="
      :reader magit-transient-read-person)

    (transient-define-argument magit-format-patch:--to ()
      :description "To"
      :class 'transient-option
      :key "C-m C-t"
      :argument "--to="
      :reader magit-transient-read-person)

    (transient-define-argument magit-format-patch:--cc ()
      :description "CC"
      :class 'transient-option
      :key "C-m C-c"
      :argument "--cc="
      :reader magit-transient-read-person)

    (transient-define-argument magit-format-patch:--output-directory ()
      :description "Output directory"
      :class 'transient-option
      :key "C-m o  "
      :shortarg "-o"
      :argument "--output-directory="
      :reader transient-read-existing-directory)

    (transient-define-prefix magit-patch-apply (file args)
      "Apply the patch file FILE."
      :man-page "git-apply"
      #("Arguments"
        ("-i" "Also apply to index" "--index")
        ("-c" "Only apply to index" "--cached")
        ("-3" "Fall back on 3way merge" ("-3" "--3way")))
      #("Actions"
        ("a"  "Apply patch" magit-patch-apply))
      (interactive
       (if (not (eq? transient-current-command 'magit-patch-apply))
           (list #f)
           (list (expand-file-name
                  (read-file-name "Apply patch: "
                                  default-directory #f #f
                                  (and$ (magit-file-at-point)
                                        (file-relative-name $))))
                 (transient-args 'magit-patch-apply))))
      (if (not file)
          (transient-setup 'magit-patch-apply)
          (magit-run-git "apply" args "--" (magit-convert-filename-for-git file))))

    (define-command (magit-patch-save file . arg-arg)
      "Write current diff into patch FILE."
      (interactive (list (read-file-name "Write patch file: " default-directory)
                         (current-prefix-arg)))
      (let ((arg (and (pair? arg-arg) (car arg-arg))))
        (unless (derived-mode-p 'magit-diff-mode)
          (user-error "Only diff buffers can be saved as patches"))
        (let ((rev (magit-buffer-diff-range))
              (typearg (magit-buffer-diff-typearg))
              (args (magit-buffer-diff-args))
              (files (magit-buffer-diff-files)))
          (cond ((eq? (*magit-patch-save-arguments*) 'buffer)
                 (when arg
                   (set! args #f)))
                ((eq? (car-safe (*magit-patch-save-arguments*)) 'exclude)
                 (unless arg
                   (set! args
                         (cl-set-difference args
                                            (cdr (*magit-patch-save-arguments*))
                                            ':test equal?))))
                ((not arg)
                 (set! args (*magit-patch-save-arguments*))))
          (with-temp-file file
            (magit-git-insert "diff" rev "-p" typearg args "--" files)))
        (magit-refresh)))

    (define-command (magit-request-pull url start end)
      "Request upstream to pull from your public repository."
      (interactive
       (list (magit-get "remote" (magit-read-remote "Remote") "url")
             (magit-read-branch-or-commit "Start" (magit-get-upstream-branch))
             (magit-read-branch-or-commit "End")))
      ;; `compose-mail' and `message-goto-body' are `message.el`'s,
      ;; which is not ported.
      (error "magit-request-pull: (schemacs message) is not ported"))))
