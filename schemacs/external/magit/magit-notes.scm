(define-library (schemacs external magit magit-notes)
  ;; GNU Magit's `lisp/magit-notes.el' (Magit 4.7.2), ported whole.
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; **Placement departure**: the two readers that a macro's keyword
  ;; slot names (`:reader magit-notes-read-ref') are defined above the
  ;; prefix, because a Scheme slot value is the procedure and must
  ;; exist when the macro's expansion runs - Emacs stores the symbol
  ;; and resolves it later (the magit-log `:-L` precedent). Everything
  ;; else is in Emacs's order.
  ;;
  (export magit-notes-merging-p magit-notes-read-ref magit-notes-read-refs
          magit-notes magit-core.notesRef magit-notes.displayRef
          magit-global-core.notesRef magit-global-notes.displayRef
          magit-notes:--ref magit-notes:--strategy
          magit-notes-edit magit-notes-remove magit-notes-merge
          magit-notes-merge-commit magit-notes-merge-abort
          magit-notes-prune magit-notes-read-args)

  (import
    (scheme base)
    (only (guile) make-parameter)
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$) (cond-let--thread$ thread$)
            (cond-let--when$ when$) (cond-let--and-let* and-let*)
            (cond-let--and-let and-let) (cond-let--if-let* if-let*)
            (cond-let--if-let if-let) (cond-let--when-let* when-let*)
            (cond-let--when-let when-let))
    (only (schemacs core seq) seq-find)
    (only (schemacs fns) concat mapcar mapconcat %length %substring)
    (only (schemacs subr) string-prefix-p)
    (only (schemacs search) string-match)
    (rename (only (schemacs search) match-string-no-properties)
            (match-string-no-properties match-str))
    (only (schemacs files) expand-file-name)
    (only (schemacs fileio) file-directory-p)
    (only (schemacs diredc) directory-files)
    (only (schemacs command) define-command)
    (only (schemacs core crm) completing-read-multiple)
    (only (schemacs transient)
          transient-define-prefix transient-define-infix
          transient-define-argument transient-args)
    (only (schemacs external magit magit-transient)
          magit--git-variable <magit--git-variable>)
    (only (schemacs external magit magit-base)
          magit-completing-read magit-read-string-ns)
    (only (schemacs external magit magit-git)
          magit-gitdir magit-get magit-get-all magit-list-notes-refnames
          magit-read-branch-or-commit magit-stash-at-point)
    (only (schemacs external magit magit-process)
          magit-run-git-with-editor magit-process-buffer))

  (begin

    ;;----------------------------------------------------------------
    ;; Readers - `:166-217', moved above the prefix (see the header).
    ;;----------------------------------------------------------------

    (define (magit-notes-read-ref prompt . rest)
      ;; (prompt &optional _initial-input history)
      (let ((history (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (and-let ((ref (magit-completing-read
                        prompt (magit-list-notes-refnames) #f #t
                        (and-let ((def (magit-get "core.notesRef")))
                          (if (string-prefix-p "refs/notes/" def)
                              (%substring def 11 (string-length def))
                            def))
                        history)))
          (if (string-prefix-p "refs/" ref)
              ref
            (concat "refs/notes/" ref)))))

    (define (magit-notes-read-refs prompt . _rest)
      ;; `magit-notes.el:178'.
      (mapcar (lambda (ref)
                (if (string-prefix-p "refs/" ref)
                    ref
                    (concat "refs/notes/" ref)))
              (completing-read-multiple
               (concat prompt ": ")
               (magit-list-notes-refnames) #f #f
               (mapconcat (lambda (ref)
                            (if (string-prefix-p "refs/notes/" ref)
                                (%substring ref 11 (string-length ref))
                                ref))
                          (magit-get-all "notes.displayRef")
                          ","))))

    ;;----------------------------------------------------------------
    ;; Commands - `:35-163'.
    ;;----------------------------------------------------------------

    (transient-define-prefix magit-notes ()
      "Edit notes attached to commits."
      :man-page "git-notes"
      #("Configure local settings"
        ("c" magit-core.notesRef)
        ("d" magit-notes.displayRef))
      #("Configure global settings"
        ("C" magit-global-core.notesRef)
        ("D" magit-global-notes.displayRef))
      #("Arguments for prune"
        :if-not magit-notes-merging-p
        ("-n" "Dry run" ("-n" "--dry-run")))
      #("Arguments for edit and remove"
        :if-not magit-notes-merging-p
        (magit-notes:--ref))
      #("Arguments for merge"
        :if-not magit-notes-merging-p
        (magit-notes:--strategy))
      #("Actions"
        :if-not magit-notes-merging-p
        ("T" "Edit"         magit-notes-edit)
        ("r" "Remove"       magit-notes-remove)
        ("m" "Merge"        magit-notes-merge)
        ("p" "Prune"        magit-notes-prune))
      #("Actions"
        :if magit-notes-merging-p
        ("c" "Commit merge" magit-notes-merge-commit)
        ("a" "Abort merge"  magit-notes-merge-abort)))

    (define (magit-notes-merging-p)
      (let ((dir (expand-file-name "NOTES_MERGE_WORKTREE" (magit-gitdir))))
        (and (file-directory-p dir)
             ;; `AND` answers `'()` here where Emacs answers nil, and
             ;; `'()` is true - the caller is a transient `:if-not`.
             (let ((files (directory-files dir #f "\\`[^.]")))
               (and (pair? files) files)))))

    (transient-define-infix magit-core.notesRef ()
      :class 'magit--git-variable
      :variable "core.notesRef"
      :reader magit-notes-read-ref
      :prompt "Set local core.notesRef")

    (transient-define-infix magit-notes.displayRef ()
      :class 'magit--git-variable
      :variable "notes.displayRef"
      :multi-value #t
      :reader magit-notes-read-refs
      :prompt "Set local notes.displayRef")

    (transient-define-infix magit-global-core.notesRef ()
      :class 'magit--git-variable
      :variable "core.notesRef"
      :global #t
      :reader magit-notes-read-ref
      :prompt "Set global core.notesRef")

    (transient-define-infix magit-global-notes.displayRef ()
      :class 'magit--git-variable
      :variable "notes.displayRef"
      :global #t
      :multi-value #t
      :reader magit-notes-read-refs
      :prompt "Set global notes.displayRef")

    (transient-define-argument magit-notes:--ref ()
      :description "Manipulate ref"
      :class 'transient-option
      :key "-r"
      :argument "--ref="
      :reader magit-notes-read-ref)

    (transient-define-argument magit-notes:--strategy ()
      :description "Merge strategy"
      :class 'transient-option
      :shortarg "-s"
      :argument "--strategy="
      :choices '("manual" "ours" "theirs" "union" "cat_sort_uniq"))

    (define-command (magit-notes-edit commit . rest)
      "Edit the note attached to COMMIT.
REF is the notes ref used to store the notes.

Interactively or when optional REF is nil use the value of Git
variable `core.notesRef' or \"refs/notes/commits\" if that is
undefined."
      (interactive (magit-notes-read-args "Edit notes"))
      (let ((ref (and (pair? rest) (car rest))))
        (magit-run-git-with-editor "notes" (and ref (concat "--ref=" ref))
                                   "edit" commit)))

    (define-command (magit-notes-remove commit . rest)
      "Remove the note attached to COMMIT.
REF is the notes ref from which the note is removed.

Interactively or when optional REF is nil use the value of Git
variable `core.notesRef' or \"refs/notes/commits\" if that is
undefined."
      (interactive (magit-notes-read-args "Remove notes"))
      (let ((ref (and (pair? rest) (car rest))))
        (magit-run-git-with-editor "notes" (and ref (concat "--ref=" ref))
                                   "remove" commit)))

    (define-command (magit-notes-merge ref)
      "Merge the notes ref REF into the current notes ref.

The current notes ref is the value of Git variable
`core.notesRef' or \"refs/notes/commits\" if that is undefined.

When there are conflicts, then they have to be resolved in the
temporary worktree \".git/NOTES_MERGE_WORKTREE\".  When
done use `magit-notes-merge-commit' to finish.  To abort
use `magit-notes-merge-abort'."
      (interactive (list (magit-read-string-ns "Merge reference")))
      (magit-run-git-with-editor "notes" "merge" ref))

    (define-command (magit-notes-merge-commit)
      "Commit the current notes ref merge.
Also see `magit-notes-merge'."
      (interactive '())
      (magit-run-git-with-editor "notes" "merge" "--commit"))

    (define-command (magit-notes-merge-abort)
      "Abort the current notes ref merge.
Also see `magit-notes-merge'."
      (interactive '())
      (magit-run-git-with-editor "notes" "merge" "--abort"))

    (define-command (magit-notes-prune . rest)
      "Remove notes about unreachable commits."
      (interactive (list (and (member "--dry-run" (transient-args 'magit-notes)) t)))
      (let ((dry-run (and (pair? rest) (car rest))))
        (when dry-run
          (magit-process-buffer))
        (magit-run-git-with-editor "notes" "prune" (and dry-run "--dry-run"))))

    ;;----------------------------------------------------------------
    ;; `magit-notes-read-args' - `:206-211'.
    ;;----------------------------------------------------------------

    (define (magit-notes-read-args prompt)
      (list (magit-read-branch-or-commit prompt (magit-stash-at-point))
            (and-let ((str (seq-find (lambda (%)
                                       (string-match "^--ref=\\(.+\\)" %))
                                     (transient-args 'magit-notes))))
              (match-str 1 str))))))
