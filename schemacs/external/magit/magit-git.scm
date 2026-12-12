(define-library (schemacs external magit magit-git)
  ;; GNU Magit's `lisp/magit-git.el' (Magit 4.7.2), ported whole.
  ;;
  ;; Upstream: https://github.com/magit/magit
  ;;
  ;; "This library implements wrappers for various Git plumbing
  ;; commands."
  ;;
  ;; **The file's own structure is the tree's seam pattern.** In Elisp,
  ;; `magit-git.el' requires only `magit-base' (and `server' for the
  ;; githook client); everything it needs from `magit-process',
  ;; `magit-mode', `magit-margin' and `with-editor' is a
  ;; `declare-function' or a bare `defvar' - resolved lazily at call
  ;; time. This port keeps that shape literally: each of those entry
  ;; points is a parameter whose value is the procedure, empty until the
  ;; library that owns it is ported and installs itself. The default
  ;; signals, naming the missing library, rather than pretending.
  ;;
  ;; **The file's read-symbol-shorthands block is the port's import
  ;; renames plus two names.** `and$', `thread$', `when$', `and-let*',
  ;; `and-let', `if-let*', `if-let', `when-let*', `when-let',
  ;; `while-let*' and `while-let' are the import renames magit-base and
  ;; magit-section already carry (the same list, for the same reason),
  ;; and `match-str' is written `match-string-no-properties' where it
  ;; occurs. `match-string' is its own longhand.
  ;;
  ;; **Named gaps**, each for something this tree does not have:
  ;;
  ;;   * the githook arm of `magit-process-git-arguments' - the
  ;;     `-c include.path=.../githooks/config' arguments and
  ;;     `magit-githook-directory'. The directory's hooks invoke
  ;;     `magit-run-git-hook', which needs `server-eval-at' and
  ;;     with-editor, neither ported; appending the configuration
  ;;     without them would make every asynchronous git invocation fail.
  ;;     `magit-githook-directory' is carried so the port is complete
  ;;     when the client lands.
  ;;   * `magit-with-editor''s body runs through
  ;;     `*magit-with-editor-function*', whose default is with-editor's
  ;;     runtime (`%with-editor-runtime' - the macro cannot be a value).
  ;;     The Windows `shell-file-name' kludge is dead here
  ;;     (`system-type' is `gnu/linux').
  ;;   * every `windows-nt' arm: `magit-git-executable''s w32 default,
  ;;     `magit--git-w32-path-hack', `magit-cygwin-mount-points''s
  ;;     standard (nil on this platform, where the C's `and' never
  ;;     reaches the sort), and the `w32-ansi-code-page' encoding in
  ;;     `magit-process-git-arguments'.
  ;;   * `magit-run-git-hook' and `magit--client-message' (the server
  ;;     client at the end of the file) - `server-eval-at' and
  ;;     `server-clients' are `server.el''s.
  ;;   * `locate-library', which the githook arm asks for; not ported.
  ;;   * `magit-current-blame-chunk' (`magit-blame.el'), resolved through
  ;;     `*magit-current-blame-chunk-function*' and called only when a
  ;;     buffer's `magit-blame-mode' is on.
  ;;
  ;; **Placement departures caused by the import graph.** `magit-git'
  ;; and `*magit-process-raise-error*' are `magit-process.el''s and
  ;; live here over the same `magit-call-git' seam, because this
  ;; file's callers need them and cannot import magit-process.
  ;; `magit-branch-prefer-remote-upstream' (`magit-branch.el:60') and
  ;; `magit-published-branches' (`:206') are declared here because
  ;; `magit-git.el' reads them; magit-branch.scm imports them from
  ;; here.
  ;;
  ;; **`magit-process.el` pieces live here too.** `magit-patch-id`
  ;; calls `magit-process-file', and `magit-git`/`*magit-process-
  ;; raise-error*` are the other two; magit-process.scm imports those,
  ;; their recording variables, `magit-toggle-subprocess-record`,
  ;; `magit-process--format-arguments`, `magit--process-coding-system`
  ;; and `magit-process-ensure-unix-line-ending` from here, since this
  ;; library is below it.
  ;;
  ;; What a reader has to know before comparing it to the C:
  ;;
  ;;   * a `defcustom' keeps its bare Emacs name and is a parameter -
  ;;     read by calling it. A `defvar' that Magit `let'-binds is a
  ;;     starred parameter; one only read and `setq`-ed is a plain
  ;;     variable (with a self-assignment where another library reads
  ;;     it, against the compiler's constant folding).
  ;;   * `magit-git-executable' is two things in Elisp, the option and
  ;;     the `defsubst' that chooses local vs remote by
  ;;     `default-directory'. The option keeps the name; the defsubst is
  ;;     `magit--git-executable' (the `comment-add-count' precedent).
  ;;   * `magit--with-temp-process-buffer' is just `with-temp-buffer'
  ;;     here. Its purpose in Emacs is to defeat a *buffer-local*
  ;;     `process-environment'; this tree's is the parameter
  ;;     `*process-environment*' (`process.scm'), which with-temp-buffer
  ;;     cannot shadow.
  ;;   * `magit-invalid-git-boolean' is `define-error''s condition in
  ;;     Emacs. This tree has one error condition, so the port raises
  ;;     `error' with the C's rendered text (`Not a Git boolean: "x"').
  ;;------------------------------------------------------------

  (import
    (scheme base)
    (only (guile) getenv u32vector->list caddr cdddr cadddr
          datum->syntax gensym syntax syntax-case
          quasisyntax unsyntax unsyntax-splicing)
    ;; The external condition renames: the same list magit-base and
    ;; magit-section carry, from `magit-git.el''s own
    ;; read-symbol-shorthands block.
    (rename (schemacs external cond-let cond-let)
            (cond-let--and$ and$)
            (cond-let--thread$ thread$)
            (cond-let--when$ when$)
            (cond-let--and-let* and-let*)
            (cond-let--and-let and-let)
            (cond-let--if-let* if-let*)
            (cond-let--if-let if-let)
            (cond-let--when-let* when-let*)
            (cond-let--when-let when-let)
            (cond-let--while-let* while-let*)
            (cond-let--while-let while-let))
    (schemacs external llama llama)
    (only (schemacs external with-editor with-editor)
          %with-editor-runtime)
    (only (schemacs external magit magit-base)
          magit--minimal-git magit--version>= magit--eol-substring
          magit-file-line magit--ext-regexp-quote magit--ellipsis
          magit-bind-match-strings magit-completing-read
          magit-completing-read-multiple magit-confirm)
    (only (schemacs external magit magit-section)
          magit-cancel-section magit--propertize-face
          magit-section-case magit-section-parent-value
          magit-point magit-thing-at-point magit-current-section
          magit-section-match magit-section-value-if
          magit--put-face magit--add-face-text-property
          magit-region-values)
    (only (schemacs core syntax-macros) dolist prog1 prog2)
    (only (schemacs core pcase) pcase pcase-lambda pcase-let pcase-let* pcase-dolist)
    (only (schemacs core derived) derived-mode-p)
    (only (schemacs core crm) *crm-prompt*)
    (only (schemacs core eieio) cl-defgeneric cl-defmethod oref)
    (only (schemacs custom) define-custom)
    (only (schemacs command) define-command current-prefix-arg)
    (only (schemacs core byte-run) define-obsolete-function-alias)
    (only (schemacs window) with-selected-window)
    (only (schemacs frame) *minibuffer*)
    (only (schemacs minibuffer)
          minibuffer-selected-window minibuffer-default
          minibuffer-default-add-function set!minibuffer-default-add-function
          minibuffer-with-setup-hook make<history>)
    (only (schemacs diredc) directory-files)
    (only (schemacs simple) deactivate-mark)
    (only (schemacs buffer)
          current-buffer default-directory with-current-buffer
          set-buffer-local-value! get-buffer-create erase-buffer
          call-with-buffer-local local-variable-p buffer-local-value
          buffer-base-buffer buffer-file-name set!buffer-file-name)
    (only (schemacs editfns)
          point point-min point-max goto-char insert
          buffer-string buffer-substring buffer-substring-no-properties
          narrow-to-region save-restriction save-excursion
          bolp bobp message format format-message char-after propertize
          *inhibit-message*)
    (only (schemacs files)
          locate-user-emacs-file make-nearby-temp-file
          file-exists-p locate-file
          executable-find exec-path *exec-suffixes*
          parse-colon-path insert-file-contents delete-file
          expand-file-name file-name-split
          file-name-parent-directory find-file-visit-truename
          file-in-directory-p file-truename file-relative-name
          file-equal-p convert-standard-filename abbreviate-file-name
          set!buffer-file-coding-system)
    (only (schemacs fileio)
          file-name-absolute-p file-executable-p file-directory-p
          make-temp-name
          directory-file-name file-name-directory file-name-as-directory
          file-name-nondirectory
          file-regular-p file-accessible-directory-p file-symlink-p)
    (only (schemacs xdisp) file-remote-p *messages-buffer-name*)
    (only (schemacs server)
          server-clients server-quote-arg server-send-string)
    (only (schemacs subr)
          flatten-tree ignore-errors with-temp-buffer split-string
          version< remq string-prefix-p string-suffix-p apply-partially
          car-safe cdr-safe last user-error
          replace-regexp-in-string delete-consecutive-dups
          delq delete-dups ensure-list string-replace shell-quote-argument
          string-trim-left string-trim-right run-hook-with-args)
    (only (schemacs hook-table) hook-name-bound? hook-name-value)
    (only (schemacs core subr-x) string-join thread-first)
    (only (schemacs core tabulated-list) tabulated-list-get-id)
    (only (schemacs textprop) get-text-property)
    (only (schemacs thingatpt) thing-at-point bounds-of-thing-at-point)
    (only (schemacs timefns) float-time format-time-string)
    (only (schemacs lread) read-from-string)
    (only (schemacs eval) run-hook-wrapped funcall)
    (only (schemacs process)
          *process-environment* *default-process-coding-system*
          process-file)
    (only (schemacs callproc)
          process-lines-ignore-status shell-file-name shell-command-switch)
    (only (schemacs keyboard) recursion-depth)
    (only (schemacs cmds) forward-char backward-char)
    (only (schemacs syntax) skip-chars-forward)
    (only (schemacs search)
          string-match string-match-p re-search-backward re-search-forward
          match-string-no-properties save-match-data regexp-quote
          match-end)
    (only (schemacs data) stringp aref string-to-number)
    (only (schemacs buffer-text) code-point->char)
    (only (schemacs coding)
          decode-coding-string *coding-system-for-read*
          *last-coding-system-used*
          coding-system-change-eol-conversion)
    (only (schemacs casefiddle) downcase)
    (only (schemacs fns)
          concat %substring %length rassoc nth nreverse mapcar length>
          sort string< string-equal string-search
          mapcan mapconcat delete length=
          make-hash-table gethash puthash nconc substring-no-properties)
    (only (schemacs core seq)
          seq-take seq-drop seq-filter seq-keep seq-difference seq-partition
          seq-some seq-find seq-remove)
    (only (schemacs core cl-seq)
          cl-set-difference cl-union cl-delete cl-position cl-find-if
          cl-assoc cl-rassoc cl-remove-if-not)
    (only (schemacs core cl-macs) cl-assert cl-case cl-letf)
    (only (schemacs core regexp-opt) regexp-opt)
    (only (schemacs core warnings) display-warning)
    (only (schemacs format-spec) format-spec)
    (only (schemacs window) pop-to-buffer)
    (only (schemacs diredc) directory-files file-attributes)
    (only (schemacs files-x) with-connection-local-variables)
    (only (schemacs env) with-environment-variables)
    (only (schemacs symbol-props) put)
    (only (schemacs version) emacs-version))

  (export
   ;; the process seams, installed by `magit-process.scm' when it lands
   *magit-process-git-function* *magit-call-git-function*
   *magit-process-buffer-function*
   *magit-process-insert-section-function* *magit-process-finish-section-function*
   *magit-process-environment-function* *magit-process-popup-time*
   *magit-process-error-message-regexps*
   magit-process-git magit-call-git magit-process-buffer
   magit-process-insert-section
   magit-process-finish-section magit-process-environment
   ;; the mode seams, installed by `magit-mode.scm'
   *magit-get-mode-buffer-function* magit-get-mode-buffer
   *magit-buffer-file-name-function* magit-buffer-file-name
   ;; the margin seam, installed by `magit-margin.scm'
   *magit-maybe-make-margin-overlay-function*
   magit-maybe-make-margin-overlay
   ;; the with-editor seam
   *magit-with-editor-function* magit-with-editor magit--with-editor
   magit-with-editor-envvar
   ;; options and variables
   magit-git-environment magit-git-output-coding-system
   magit-git-executable magit-remote-git-executable
   magit-run-hooks-from-githooks magit-user-githook-file
   magit-githook-directory magit-git-global-arguments
   magit-prefer-remote-upstream magit-list-refs-namespaces
   magit-list-refs-sortby magit-cygwin-mount-points
   *magit-git-debug* magit--refresh-cache *magit--refresh-cache*
   magit--git-version-regexp magit--host-git-version-cache
   ;; the command
   magit-toggle-git-debug
   ;; the plumbing
   magit--early-process-lines magit--with-refresh-cache
   magit--with-temp-process-buffer magit--git-executable
   magit-process-git-arguments--split magit-process-git-arguments
   magit-git-exit-code magit-git-success magit-git-failure
   magit-git-string-ng magit-git-str magit-git-output
   magit-git-true magit-git-false magit-git-config-p
   magit-git-insert magit--git-insert magit--locate-error-message
   magit-git-string magit-git-lines magit-git-items
   magit-git-wash magit--git-wash magit-git-executable-find
   ;; git version
   magit-git-version>= magit-git-version< magit-git-version
   magit-git-version-assert magit--safe-git-version
   magit-debug-git-executable
   ;; variables - magit-git.el:875
   magit-config-get-from-cached-list magit-get magit-get-all
   magit-get-boolean magit-set magit-set-all
   magit-status-show-untracked-files
   ;; repository - magit-git.el:944
   magit--safe-default-directory magit--with-safe-default-directory
   magit-git-dir magit-gitdir magit--separated-gitdirs
   magit--record-separated-gitdir magit-toplevel magit--toplevel-safe
   magit-with-toplevel
   ;; repository predicates - magit-git.el:1144
   magit--assert-usable-git magit--not-inside-repository-error
   magit-inside-gitdir-p magit-inside-worktree-p magit-bare-repo-p
   magit--assert-default-directory magit-git-repo-p
   ;; files - magit-git.el:1191
   magit-file-ignored-p magit-file-tracked-p
   magit-list-files magit-tracked-files magit-untracked-files
   magit--untracked-directories magit-list-untracked-files
   magit-ignored-files magit-modified-files magit-unstaged-files
   magit-staged-files magit-binary-files magit-unmerged-files
   magit-stashed-files magit-removed-files magit-skip-worktree-files
   magit-assume-unchanged-files magit-revision-files
   magit-revision-directories magit-changed-files magit-renamed-files
   magit-file-relative-name magit--rev-file-name
   magit-expand-git-file-name magit-convert-filename-for-git
   magit-decode-git-path magit-file-at-point magit-current-file
   magit-file-status
   ;; blobs - magit-git.el:1471
   magit-blob-p magit-blob-oid magit--file-index-stages
   magit--insert-blob-contents
   ;; predicates - magit-git.el:1507
   magit-no-commit-p magit-merge-commit-p magit-anything-staged-p
   magit-anything-unstaged-p magit-anything-modified-p
   magit-anything-unmerged-p magit-module-worktree-p
   magit-module-no-worktree-p magit-ignore-submodules-p
   ;; revisions and references - magit-git.el:1541
   magit-rev-parse magit-rev-parse-safe magit-rev-parse-true
   magit-rev-parse-false magit-rev-parse-p magit-rev-verify
   magit-commit-p magit-commit-oid magit--rev-dereference
   magit-merge-base magit-rev-ancestor-p magit-rev-equal magit-rev-eq
   magit-rev-head-p magit-rev-author-p magit-rev-name magit-rev-branch
   magit-rev-fixup-target magit-get-shortname magit-name-branch
   magit-name-local-branch magit-name-remote-branch magit-name-tag
   magit-ref-abbrev magit-ref-fullname magit-ref-ambiguous-p
   magit-ref-maybe-qualify magit-ref-exists-p magit-ref-equal
   magit-ref-eq magit-headish
   ;; branch queries - magit-git.el:1750
   *magit-current-blame-chunk-function* magit-current-blame-chunk
   magit-branch-at-point magit--painted-branch-at-point
   magit-local-branch-at-point magit-remote-branch-at-point
   magit-commit-at-point magit-branch-or-commit-at-point
   magit-tag-at-point magit-stash-at-point magit-remote-at-point
   magit-module-at-point magit-repository-at-point
   magit-get-current-branch magit-get-previous-branch-timeout
   magit-get-previous-branch magit--set-default-branch
   magit--get-default-branch magit-branch-prefer-remote-upstream
   magit-set-upstream-branch magit-get-upstream-ref
   magit-get-upstream-branch magit-get-local-upstream-branch
   magit-get-indirect-upstream-branch magit-get-upstream-remote
   magit-get-unnamed-upstream magit--unnamed-upstream-p
   magit--valid-upstream-p magit-get-current-remote
   magit-get-push-remote magit-get-push-branch magit-get-@{push}-branch
   magit-get-remote magit-get-some-remote magit-primary-remote-names
   magit-primary-remote magit-branch-merged-p
   ;; refs - magit-git.el:2100
   magit-get-tracked magit-split-branch-name magit-get-current-tag
   magit-get-next-tag magit-list-refs magit-list-branches
   magit-list-local-branches magit-list-remote-branches
   magit-list-related-branches magit-list-containing-branches
   magit-published-branches magit-list-publishing-branches
   magit-list-merged-branches magit-list-unmerged-branches
   magit-list-unmerged-to-upstream-branches
   magit-list-branches-pointing-at magit-list-refnames
   magit-special-refnames magit-list-special-refnames
   magit-list-branch-names magit-list-local-branch-names
   magit-list-remote-branch-names magit-format-refs magit-list-remotes
   magit-list-tags magit-list-stashes magit-list-active-notes-refs
   magit-list-notes-refnames magit-remote-list-tags
   magit-remote-list-branches magit-remote-list-refs magit-remote-head
   ;; modules, worktrees and the predicates - magit-git.el:2332
   magit-list-modified-modules magit-list-module-paths
   magit-list-module-names magit-get-submodule-name
   magit-list-worktrees magit-symbolic-ref-p magit-ref-p
   magit-branch-p magit-local-branch-p magit-remote-branch-p
   magit-tag-p magit-annotated-tag-p magit-lightweight-tag-p
   magit-remote-p magit-branch-set-face
   magit-main-branch-names magit-long-lived-branches magit-main-branch
   magit-rev-diff-count
   ;; the process seam `magit-git' itself (magit-process.el:448)
   *magit-process-raise-error* magit-git
   ;; magit-process.el pieces this file needs - magit-process.el:242-560
   magit-process-ensure-unix-line-ending
   *magit-process-record-invocations*
   *magit-process-record-buffer-name*
   *magit-process-record-entry-format*
   magit-toggle-subprocess-record
   magit-process--format-arguments magit--process-coding-system
   magit-process-file
   ;; the abbreviations and formats - magit-git.el:2533
   magit-abbrev-length magit-abbrev-arg magit-rev-abbrev
   magit--abbrev-if-oid magit-commit-children magit-commit-parents
   magit-patch-id magit-rev-format magit-rev-insert-format
   magit-format-rev-summary magit-ref-namespaces
   magit-format-ref-labels magit-object-type
   ;; the macros, tree building, ranges and thingatpt - magit-git.el:2726
   magit-with-blob magit-with-temp-index
   magit-commit-tree magit-commit-worktree magit-update-files
   magit-update-ref magit-range-re magit-split-range
   magit--split-range-raw magit-hash-range magit-revision-faces
   magit-thingatpt--git-revision magit-thingatpt--git-revision-range
   ;; the completion readers - magit-git.el:2892
   magit-revision-history magit--minibuf-default-add-commit
   magit-read-branch magit-read-branch-or-commit magit-read-range-or-commit
   magit-read-range magit-read-remote-branch magit-read-refspec
   magit-read-local-branch magit-read-local-branch-or-commit
   magit-read-local-branch-or-ref magit-read-other-branch
   magit-read-other-branch-or-commit magit-read-other-branches-or-commits
   magit-read-other-local-branch magit-read-branch-prefer-other
   magit-read-upstream-branch magit-read-starting-point
   magit--default-starting-point magit-read-tag magit-read-stash
   magit-read-shelved-branch magit-read-remote magit-read-remote-or-url
   magit-read-module-path magit-module-confirm
   ;; Git hooks - magit-git.el:3218
   magit-run-git-hook magit--client-message
   ;; the obsolete aliases - magit-git.el:3247
   magit-git-string-p magit-rev-verify-commit magit-rev-hash
   magit--abbrev-if-hash)

  (begin

    ;;----------------------------------------------------------------
    ;; Options - magit-git.el:75
    ;;------------------------------------------------------------------

    (define magit-git-environment
      ;; GNU Emacs's `magit-git-environment' (`magit-git.el:84'):
      ;; "Prepended to `process-environment' while running git."
      ;; A plain `defvar` - never `let`-bound - read by
      ;; `magit-process.scm' as well as here, so the self-assignment
      ;; below keeps a compiled reader in another library from folding
      ;; it (the 2026-11-15 rule).
      ;;--------------------------------------------------------------
      (list (format "INSIDE_EMACS=%s,magit" emacs-version)))
    (set! magit-git-environment magit-git-environment)

    (define-custom magit-git-output-coding-system #f
      "Coding system for receiving output from Git.

If non-nil, the Git config value `i18n.logOutputEncoding' should
be set via `magit-git-global-arguments' to value consistent with
this."
      ;; The C's standard is `(and (eq system-type 'windows-nt) 'utf-8)',
      ;; which is nil on this platform; the arm is dead here.
      :package-version '(magit . "2.9.0")
      :group 'magit-process
      :type '(choice (coding-system :tag "Coding system to decode Git output")
                     (const :tag "Use system default" nil)))

    (define (magit--early-process-lines program . args)
      "Only used to initialize custom options."
      ;; "`magit-process-environment' isn't defined yet and uses this
      ;; function, so it cannot be used here." The C's
      ;; `ignore-error file-missing' catches one condition; this tree
      ;; has a single error type, and `ignore-errors' (which re-raises a
      ;; quit) is the nearest - a missing program is what it is for.
      ;;--------------------------------------------------------------
      (parameterize ((*process-environment*
                      (append magit-git-environment (*process-environment*))))
        (ignore-errors
         (apply process-lines-ignore-status program args))))

    (define magit--git-w32-path-hack #f)
    ;; ^ GNU Emacs's `magit--git-w32-path-hack' (`magit-git.el:109').
    ;; Only the Windows arm of `magit-git-executable''s default writes
    ;; it; the variable is carried so the table is complete.

    (define-custom magit-git-executable "git"
      "The Git executable used by Magit on the local host.
On remote machines `magit-remote-git-executable' is used instead."
      ;; The C's standard has two platform arms before `"git"': the
      ;; Windows arm (which resolves the non-wrapper `bin/git.exe' and
      ;; records a PATH hack in `magit--git-w32-path-hack') and the
      ;; Darwin arm (`(and (eq system-type 'darwin) (executable-find
      ;; "git"))'). `system-type' is `gnu/linux' here, so `"git"' is
      ;; the whole standard.
      :package-version '(magit . "3.2.0")
      :group 'magit-process
      :type 'string)

    (define-custom magit-remote-git-executable "git"
      "The Git executable used by Magit on remote machines.
On the local host `magit-git-executable' is used instead.
Consider customizing `tramp-remote-path' instead of this
option."
      :package-version '(magit . "3.2.0")
      :group 'magit-process
      :type 'string)

    (define-custom magit-run-hooks-from-githooks #t
      "Whether Git hooks may run Lisp hooks.

By default the Lisp hook `magit-common-git-post-commit-functions' is
run by the Git hooks `post-commit', `post-merge' and `post-rewrite'.
Use `magit-user-githook-file' (which see) to define additional hooks.

Git hooks can only run Lisp hooks, if Magit invokes Git asynchronously
and on the local machine, `with-editor-emacsclient-executable' is set,
and at least Git v2.54.0 is used."
      :package-version '(magit . "4.6.0")
      :group 'magit-process
      :type 'boolean)

    (define-custom magit-user-githook-file (locate-user-emacs-file "magit-githooks")
      "File containing user Git hook to Lisp hook mappings.

Magit ships with one such mapping, defined in the included file
\"githooks/config\", which looks like this:

[hook \"magit-common-post-commit\"]
  event = post-commit
  event = post-merge
  event = post-rewrite
  command = magit-run-git-hook magit-common-git-post-commit-functions

That file should not be edited by users, as those edits would be lost
when Magit is updated; instead the file specified by this option, has
to be used, to add additional mappings.

See the git-hook(1) and githooks(5) manpages for details about the
Git part.  The command should always use the \"magit-run-git-hook\"
executable, which takes the name of the Lisp hook to be run as the
first argument.

See also `magit-run-hooks-from-githooks'."
      :package-version '(magit . "4.6.0")
      :group 'magit-process
      :type 'file)

    (define magit-githook-directory #f)
    ;; ^ GNU Emacs's `magit-githook-directory' (`magit-git.el:201'):
    ;; "Directory containing files Magit needs to map Git to Lisp hooks."
    ;; Its value is set by `magit-process-git-arguments' - whose githook
    ;; arm is a named gap here - when it is first needed; a user may set
    ;; it to another directory.
    (set! magit-githook-directory magit-githook-directory)

    (define-custom magit-git-global-arguments
      '("--no-pager" "--literal-pathspecs"
        "-c" "core.preloadIndex=true"
        "-c" "log.showSignature=false"
        "-c" "color.ui=false"
        "-c" "color.diff=false"
        "-c" "diff.noPrefix=false")
      "Global Git arguments.

The arguments set here are used every time the git executable is run
as a subprocess.  They are placed right after the executable itself
and before the git command - as in \"git HERE... COMMAND REST\".
See the manpage `git(1)' for valid arguments.

Be careful what you add here, especially if you are using Tramp to
connect to servers with ancient Git versions.  Never remove anything
that is part of the default value, unless you really know what you
are doing.  And think very hard before adding something; it will be
used every time Magit runs Git for any purpose."
      ;; The C's standard appends `("-c" "i18n.logOutputEncoding=UTF-8")'
      ;; on `windows-nt'; dead here.
      :package-version '(magit . "4.3.2")
      :group 'magit-commands
      :group 'magit-process
      :type '(repeat string))

    (define-custom magit-prefer-remote-upstream #f
      "Whether to favor remote branches when reading the upstream branch.

This controls whether commands that read a branch from the user
and then set it as the upstream branch, offer a local or a remote
branch as default completion candidate, when they have the choice.

This affects all commands that use `magit-read-upstream-branch'
or `magit-read-starting-point', which includes most commands
that change the upstream and many that create new branches."
      :package-version '(magit . "2.4.2")
      :group 'magit-commands
      :type 'boolean)

    (define-custom magit-list-refs-namespaces
      '("refs/heads"
        "refs/remotes"
        "refs/tags")
      "List of ref namespaces considered when reading a ref.

This controls which refs are returned by `magit-list-refs', which
is called by functions like `magit-list-branch-names' to generate
the collection of refs.  Additionally namespaces appear in the same
order as specified here."
      :package-version '(magit . "4.4.0")
      :group 'magit-commands
      :type '(repeat string))

    (define-custom magit-list-refs-sortby #f
      "How to sort the ref collection in the prompt.

This affects commands that read a ref.  More specifically, it
controls the order of refs returned by `magit-list-refs', which
is called by functions like `magit-list-branch-names' to generate
the collection of refs.  By default, refs are sorted according to
their full refname (i.e., \"refs/...\").

Any value accepted by the \"--sort\" flag of \"git for-each-ref\" can
be used.  For example, \"-creatordate\" places refs with more
recent committer or tagger dates earlier in the list.  A list of
strings can also be given in order to pass multiple sort keys to
\"git for-each-ref\".

Regardless of what is specified here, refs are first sorted by
namespace, according to the order of `magit-list-refs-namespaces'.

Note that, depending on the completion framework you use, this
may not be sufficient to change the order in which the refs are
displayed.  It only controls the order of the collection passed
to `magit-completing-read' or, for commands that support reading
multiple strings, `read-from-minibuffer'.  The completion
framework ultimately determines how the collection is displayed."
      :package-version '(magit . "2.11.0")
      :group 'magit-miscellaneous
      :type '(choice string (repeat string)))

    (define-custom magit-cygwin-mount-points #f
      "Alist of (CYGWIN . WIN32) directory names.
Sorted from longest to shortest CYGWIN name."
      ;; The C's standard is a `sort' of the `mount' output, evaluated
      ;; only when `system-type' is `windows-nt'; on this platform the
      ;; `and' stops at its first test and the standard is nil.
      :package-version '(magit . "2.3.0")
      :group 'magit-process
      :type '(alist :key-type string :value-type directory))

    ;;----------------------------------------------------------------
    ;; Git - magit-git.el:320
    ;;------------------------------------------------------------------

    (define *magit-git-debug* (make-parameter #f))
    ;; ^ GNU Emacs's `magit-git-debug' (`magit-git.el:320'): "Whether
    ;; and how to enable additional debugging of git errors. ... This can
    ;; also be a function, which takes one argument, the error output as
    ;; a string. This is intended for internal use and is established
    ;; using let-bindings around critical code." A parameter: Emacs
    ;; `let`-binds it.

    (define-command (magit-toggle-git-debug)
      "Toggle whether additional git errors are reported.

Magit basically calls git for one of these two reasons: for
side-effects or to do something with its standard output.

When git is run for side-effects then its output, including error
messages, go into the process buffer which is shown when using \
\\<magit-mode-map>\\[magit-process-buffer].

When git's output is consumed in some way, then it would be too
expensive to also insert it into this buffer, but with this command
that can be enabled temporarily.  In that case, if git returns with
a non-zero exit status, then at least its standard error is inserted
into this buffer.

See info node `(magit)Debugging Tools' for more information."
      (interactive)
      (*magit-git-debug* (not (*magit-git-debug*)))
      (message "Additional reporting of Git errors %s"
               (if (*magit-git-debug*) "enabled" "disabled")))

    (define *magit--refresh-cache* (make-parameter #f))
    ;; ^ GNU Emacs's `magit--refresh-cache' (`magit-git.el:353'):
    ;; "Cache used during refreshes and other expensive operations.
    ;; If non-nil, this has the form ((HITS . COUNT) . ENTRIES)." A
    ;; parameter: `magit-status.el' and `magit-mode.el' `let`-bind it
    ;; around a refresh, which is this tree's test for one.

    (define-syntax magit--with-refresh-cache
      ;; GNU Emacs's `magit--with-refresh-cache' (`magit-git.el:364').
      ;;
      ;; The C's `incf' and `push' on `(caar cache)' and `(cdr cache)'
      ;; are general places; this tree's `incf'/`push' macros only take
      ;; a variable, so the cons cells are written through `set-car!'/
      ;; `set-cdr!' directly. `if-let' is cond-let's.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ key body ...)
         (let ((k key))
           (if (*magit--refresh-cache*)
               (begin
                 (unless (zero? (recursion-depth))
                   (*magit--refresh-cache* #f))
                 (let ((hit (assoc k (cdr (*magit--refresh-cache*)))))
                   (if hit
                       (begin
                         (let ((hits (car (*magit--refresh-cache*))))
                           (set-car! hits (+ (car hits) 1)))
                         (cdr hit))
                       (let ((value (begin body ...)))
                         (when (zero? (recursion-depth))
                           (let ((counter (car (*magit--refresh-cache*))))
                             (set-cdr! counter (+ (cdr counter) 1))
                             (*magit--refresh-cache*
                              (cons (car (*magit--refresh-cache*))
                                    (cons (cons k value)
                                          (cdr (*magit--refresh-cache*)))))))
                         value))))
               (begin body ...))))))

    (define magit-with-editor-envvar "GIT_EDITOR")
    ;; ^ GNU Emacs's `magit-with-editor-envvar' (`magit-git.el:383'):
    ;; "The environment variable exported by `magit-with-editor'.
    ;; Set this to \"GIT_SEQUENCE_EDITOR\" if you do not want to use Emacs
    ;; to edit commit messages but would like to do so to edit rebase
    ;; sequences."
    (set! magit-with-editor-envvar magit-with-editor-envvar)

    (define *magit-with-editor-function*
      (make-parameter
       (lambda (envvar thunk) (%with-editor-runtime envvar thunk))))
    ;; ^ The with-editor seam. Emacs's `magit-with-editor' expands to
    ;; `(with-editor* magit-with-editor-envvar BODY...)', and
    ;; `with-editor*' is the with-editor package's macro. The seam takes
    ;; the environment variable's name and a thunk for the body, and its
    ;; default is with-editor's runtime - a procedure, where Emacs
    ;; splices the macro, because a library's macro cannot be applied as
    ;; a value here. A test that wants to skip setting an editor up
    ;; overrides the parameter.

    (define-custom *magit-process-popup-time* -1
      "Popup the process buffer if a command takes longer than this many seconds."
      :type '(choice (const :tag "Never" -1)
                     (const :tag "Immediately" 0)
                     (integer :tag "After this many seconds"))
      :group 'magit-process)
    ;; ^ GNU Emacs's `magit-process-popup-time' (`magit-process.el').
    ;; **Placement departure**: Emacs declares it in magit-process.el,
    ;; but `magit-with-editor' below binds it before that library is
    ;; loaded, so the single declaration lives here; magit-process.scm
    ;; imports and re-exports it.

    (define (magit--with-editor envvar thunk)
      ;; The C's `(with-editor* magit-with-editor-envvar BODY...)' goes
      ;; through `*magit-with-editor-function*', which is with-editor's
      ;; runtime - a library's macro cannot be applied as a value here.
      ;;--------------------------------------------------------------
      (let ((f (*magit-with-editor-function*)))
        (if f
            (f envvar thunk)
            (error "magit-with-editor: the with-editor seam is unset"))))

    (define-syntax magit-with-editor
      ;; GNU Emacs's `magit-with-editor' (`magit-git.el:389'): "Like
      ;; `with-editor*' but let-bind some more variables. Also respect
      ;; the value of `magit-with-editor-envvar', prevent the process
      ;; buffer from popping up, and on Windows possibly employ a kludge
      ;; to fix an unusable value of `shell-file-name'."
      ;;
      ;; The Windows arm's `(let ((shell-file-name ...)) ...)' around the
      ;; body is not carried (`system-type' is `gnu/linux', where the
      ;; C's `and' never fires); the popup binding is Emacs's `let' of
      ;; `magit-process-popup-time' and is a `parameterize' here.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ body ...)
         (parameterize ((*magit-process-popup-time* -1))
           (magit--with-editor magit-with-editor-envvar
                               (lambda () body ...))))))

    (define-syntax magit--with-temp-process-buffer
      ;; GNU Emacs's `magit--with-temp-process-buffer'
      ;; (`magit-git.el:410'): "Like `with-temp-buffer', but propagate
      ;; `process-environment' binding. When that variable is
      ;; buffer-local in the previously current buffer, it is not
      ;; propagated by `with-temp-buffer' ...".
      ;;
      ;; Nothing to do here: this tree's `process-environment' is the
      ;; parameter `*process-environment*' (`process.scm'), and a
      ;; `with-temp-buffer' body inherits it like any other parameter
      ;; binding. The macro is kept because every call site is Emacs's,
      ;; and the named form documents the intent.
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ body ...)
         (with-temp-buffer body ...))))

    (define (magit--git-executable)
      "Return the value of `magit-git-executable' or
`magit-remote-git-executable'. The variable is chosen depending on
whether `default-directory' is remote."
      ;; GNU Emacs's `magit-git-executable` the *defsubst*
      ;; (`magit-git.el:441'); the defcustom of the same name keeps its
      ;; name and is a parameter, so the defsubst is
      ;; `magit--git-executable' - the `comment-add-count' precedent.
      ;;--------------------------------------------------------------
      (if (file-remote-p (default-directory))
          (magit-remote-git-executable)
          (magit-git-executable)))

    (define (magit-process-git-arguments--split program args)
      ;; GNU Emacs's `magit-process-git-arguments--split'
      ;; (`magit-git.el:449'): split ARGS into the global arguments that
      ;; precede the git command and the command's own (the C's
      ;; `while` is a named loop here, so an empty LOCAL is tested
      ;; rather than `(car '())`-ed).
      ;;--------------------------------------------------------------
      (if (equal? program (magit--git-executable))
          (let* ((length (length (magit-git-global-arguments)))
                 (global (seq-take args length))
                 (local (seq-drop args length)))
            (let loop ((global global) (local local))
              (if (and (pair? local) (equal? (car local) "-c"))
                  (loop (append global (seq-take local 2))
                        (seq-drop local 2))
                  (list global local))))
          (list #f args)))

    (define (magit-process-git-arguments args . rest)
      "Prepare ARGS for a function that invokes Git.

Magit has many specialized functions for running Git; they all
pass arguments through this function before handing them to Git,
to do the following.

* Prepend `magit-git-global-arguments' to ARGS.
* If ASYNC is non-nil, potentially add additional arguments to load
  the hook configuration in \"/path/to/magit/githooks/config\" and/or
  `magit-user-githook-file'.
* Flatten ARGS, removing nil arguments.
* If `system-type' is `windows-nt', encode ARGS to `w32-ansi-code-page'."
      ;; The ASYNC / `githookp' arm is a named gap (see the header): the
      ;; `-c include.path=.../githooks/config' arguments launch
      ;; `magit-run-git-hook', which needs `server-eval-at' and
      ;; with-editor. The `windows-nt' encoding arm is dead here.
      ;;--------------------------------------------------------------
      (append (magit-git-global-arguments)
              (flatten-tree args)))

    ;;----------------------------------------------------------------
    ;; The process seams
    ;;------------------------------------------------------------------
    ;;
    ;; In Emacs these are `declare-function`s: magit-git.el loads
    ;; without magit-process.el and resolves them at call time. The
    ;; port keeps that laziness as parameters - empty until the library
    ;; that owns them is ported, and then installed by it.

    (define *magit-process-git-function* (make-parameter #f))
    (define *magit-call-git-function* (make-parameter #f))
    (define *magit-process-buffer-function* (make-parameter #f))
    (define *magit-process-insert-section-function* (make-parameter #f))
    (define *magit-process-finish-section-function* (make-parameter #f))
    (define *magit-process-environment-function* (make-parameter #f))
    (define *magit-get-mode-buffer-function* (make-parameter #f))
    (define *magit-buffer-file-name-function* (make-parameter #f))
    (define *magit-maybe-make-margin-overlay-function* (make-parameter #f))

    (define (magit-process-git destination . args)
      ;; `magit-process-git' (`magit-process.el:522'): "(destination
      ;; &rest args)". Callers pass the arguments either as a list
      ;; (`(magit-process-git nil args)') or spread (`(magit-process-git
      ;; t "version")'), exactly as in Emacs; the seam receives the same
      ;; shape and flattens as `magit-process.el' does.
      ;;--------------------------------------------------------------
      (let ((f (*magit-process-git-function*)))
        (if f
            (apply f destination args)
            (error "magit-process-git: load `(schemacs external magit magit-all)' first"))))

    (define (magit-call-git . args)
      ;; `magit-call-git' (`magit-process.el:768'): "Call Git with
      ;; ARGS and return its exit code." `magit-set-all' is this file's
      ;; one caller; it is declared like the rest of magit-process's
      ;; entry points and resolved through its seam.
      ;;--------------------------------------------------------------
      (let ((f (*magit-call-git-function*)))
        (if f
            (apply f args)
            (error "magit-call-git: load `(schemacs external magit magit-all)' first"))))

    (define *magit-process-raise-error* (make-parameter #f))
    ;; ^ GNU Emacs's `magit-process-raise-error'
    ;; (`magit-process.el:446'): a `defvar` that `magit-git'
    ;; `let`-binds - so a parameter here, and magit-process.scm reads
    ;; it through this binding when it lands.

    (define (magit-git . args)
      ;; `magit-git' (`magit-process.el:448'): "Call Git synchronously
      ;; in a separate process, for side-effects. ... If Git exits with
      ;; a non-zero status, then raise an error." Its body is
      ;; magit-process.el's, over the `magit-call-git' seam; it lives
      ;; here (a placement departure) because magit-process.scm is not
      ;; ported and this file's callers need it.
      ;;--------------------------------------------------------------
      (parameterize ((*magit-process-raise-error* #t))
        (magit-call-git args)))

    (define (magit-buffer-file-name)
      ;; `magit-buffer-file-name' (`magit-mode.el:735'): "Return the
      ;; file or directory that the current Magit buffer deals with."
      ;; `magit-mode.el`'s function; resolved through its seam.
      ;;--------------------------------------------------------------
      (let ((f (*magit-buffer-file-name-function*)))
        (if f
            (f)
            (error "magit-buffer-file-name: load `(schemacs external magit magit-all)' first"))))

    (define (magit-process-buffer . rest)
      ;; `magit-process-buffer' (`magit-process.el:369'): "(&optional
      ;; nodisplay)".
      ;;--------------------------------------------------------------
      (let ((f (*magit-process-buffer-function*)))
        (if f
            (f (and (pair? rest) (car rest)))
            (error "magit-process-buffer: load `(schemacs external magit magit-all)' first"))))

    (define (magit-process-insert-section pwd program args . rest)
      ;; `magit-process-insert-section' (`magit-process.el:821'):
      ;; "(pwd program args &optional errcode errlog face)".
      ;;--------------------------------------------------------------
      (let ((f (*magit-process-insert-section-function*)))
        (if f
            (apply f pwd program args rest)
            (error "magit-process-insert-section: load `(schemacs external magit magit-all)' first"))))

    (define (magit-process-finish-section section exit-code)
      ;; `magit-process-finish-section' (`magit-process.el:1334'):
      ;; "(section exit-code)".
      ;;--------------------------------------------------------------
      (let ((f (*magit-process-finish-section-function*)))
        (if f
            (f section exit-code)
            (error "magit-process-finish-section: load `(schemacs external magit magit-all)' first"))))

    (define (magit-process-environment)
      ;; `magit-process-environment' (`magit-process.el:550').
      ;;--------------------------------------------------------------
      (let ((f (*magit-process-environment-function*)))
        (if f
            (f)
            (error "magit-process-environment: load `(schemacs external magit magit-all)' first"))))

    (define (magit-get-mode-buffer mode . rest)
      ;; `magit-get-mode-buffer' (`magit-mode.el:875'): "(mode &optional
      ;; value frame)".
      ;;--------------------------------------------------------------
      (let ((f (*magit-get-mode-buffer-function*)))
        (if f
            (apply f mode rest)
            (error "magit-get-mode-buffer: load `(schemacs external magit magit-all)' first"))))

    (define (magit-maybe-make-margin-overlay)
      ;; `magit-maybe-make-margin-overlay' (`magit-margin.el').
      ;;--------------------------------------------------------------
      (let ((f (*magit-maybe-make-margin-overlay-function*)))
        (if f
            (f)
            (error "magit-maybe-make-margin-overlay: load `(schemacs external magit magit-all)' first"))))

    (define *magit-process-error-message-regexps*
      (make-parameter
       (list "^\\*ERROR\\*: Canceled by user$"
             "^\\(?:error\\|fatal\\|git\\): \\(.*\\)$"
             "^\\(Cannot rebase:.*\\)$")))
    ;; ^ GNU Emacs's `magit-process-error-message-regexps'
    ;; (`magit-process.el:1248'): a hook whose entries are *regexp
    ;; strings*, run through `run-hook-wrapped' by
    ;; `magit--locate-error-message'. A parameter, as this tree's hooks
    ;; are; magit-process.scm imports and re-exports it.

    ;;----------------------------------------------------------------
    ;; The plumbing - magit-git.el:508
    ;;------------------------------------------------------------------

    (define (magit-git-exit-code . args)
      "Execute Git with ARGS, returning its exit code."
      (magit-process-git #f args))

    (define (magit-git-success . args)
      "Execute Git with ARGS, returning t if its exit code is 0."
      (zero? (magit-git-exit-code args)))

    (define (magit-git-failure . args)
      "Execute Git with ARGS, returning t if its exit code is 1."
      (= 1 (magit-git-exit-code args)))

    (define (magit-git-string-ng . args)
      "Execute Git with ARGS, returning the first line of its output.
If the exit code isn't zero or if there is no output, then that
is considered an error, but instead of actually signaling an
error, return nil.  Additionally the output is put in the process
buffer (creating it if necessary) and the error message is shown
in the status buffer (provided it exists).

This is an experimental replacement for `magit-git-string', and
still subject to major changes."
      (magit--with-refresh-cache
          (list (default-directory) 'magit-git-string-ng args)
        (magit--with-temp-process-buffer
         (let* ((args (magit-process-git-arguments args))
                (status (magit-process-git #t args)))
           (if (zero? status)
               (and (not (bobp))
                    (begin
                      (goto-char (point-min))
                      (magit--eol-substring)))
               (begin
                 (let ((buf (current-buffer)))
                   (with-current-buffer (magit-process-buffer #t)
                     (magit-process-insert-section
                      (default-directory) (magit-git-executable) args
                      status buf
                      'magit-section-secondary-heading)))
                 (when-let ((status-buf (magit-get-mode-buffer 'magit-status-mode)))
                   (let ((msg (magit--locate-error-message)))
                     (with-current-buffer status-buf
                       (set-buffer-local-value! status-buf 'magit-this-error msg))))
                 #f))))))

    (define (magit-git-str . args)
      "Execute Git with ARGS, returning the first line of its output.
If there is no output, return nil.  If the output begins with a
newline, return an empty string.  Like `magit-git-string' but
ignore `magit-git-debug'."
      (let ((args (flatten-tree args)))
        (magit--with-refresh-cache (cons (default-directory) args)
          (magit--with-temp-process-buffer
           (magit-process-git (list #t #f) args)
           ;; Emacs's `(unless (bobp) ...)' answers nil in an empty
           ;; buffer; Scheme's `unless' answers the unspecified value,
           ;; which is true. A failed git run with no output is the
           ;; ordinary way to reach it (`(magit-toplevel)' outside a
           ;; repository), and the unspecified value then flowed into
           ;; `file-name-absolute-p'.
           (if (bobp)
               #f
               (begin
                 (goto-char (point-min))
                 (magit--eol-substring)))))))

    (define (magit-git-output . args)
      "Execute Git with ARGS, returning its output."
      (let ((args (flatten-tree args)))
        (magit--with-refresh-cache (cons (default-directory) args)
          (magit--with-temp-process-buffer
           (magit-process-git (list #t #f) args)
           (buffer-substring-no-properties (point-min) (point-max))))))

    (define (magit-git-true . args)
      "Execute Git with ARGS, returning t if it prints \"true\".
If it prints \"false\", then return nil.  For any other output
signal `magit-invalid-git-boolean'."
      ;; The C's `define-error` condition is the tree's one error, with
      ;; the C's rendered text: `Not a Git boolean: "x"'.
      ;;--------------------------------------------------------------
      (let ((output (magit-git-output args)))
        (cond ((and (string? output)
                    (or (string=? output "true") (string=? output "true\n")))
               #t)
              ((and (string? output)
                    (or (string=? output "false") (string=? output "false\n")))
               #f)
              (else (error "Not a Git boolean: ~s" output)))))

    (define (magit-git-false . args)
      "Execute Git with ARGS, returning t if it prints \"false\".
If it prints \"true\", then return nil.  For any other output
signal `magit-invalid-git-boolean'."
      (let ((output (magit-git-output args)))
        (cond ((and (string? output)
                    (or (string=? output "true") (string=? output "true\n")))
               #f)
              ((and (string? output)
                    (or (string=? output "false") (string=? output "false\n")))
               #t)
              (else (error "Not a Git boolean: ~s" output)))))

    (define (magit-git-config-p variable . rest)
      "Return the boolean value of the Git variable VARIABLE.
VARIABLE has to be specified as a string.  If VARIABLE is unset,
return nil by default, unless DEFAULT is non-nil, in which case
return t.  Signal an error if VARIABLE is set but not a boolean."
      (let ((default (and (pair? rest) (car rest))))
        (let ((args (list "config" "--bool" "--default"
                          (if default "true" "false")
                          variable)))
          (magit--with-refresh-cache (cons (default-directory) args)
            (magit--with-temp-process-buffer
             (let ((status (magit-process-git #t args))
                   (output (buffer-substring (point-min) (- (point-max) 1))))
               (if (zero? status)
                   (string=? output "true")
                   (error "Not a Git boolean: ~s" output))))))))

    (define (magit-git-insert . args)
      "Execute Git with ARGS, insert stdout at point and return exit code.
If `magit-git-debug' is non-nil and the exit code is non-zero, then
insert the run command and stderr into the process buffer."
      (apply magit--git-insert #f args))

    (define (magit--git-insert return-error . args)
      (let ((args (flatten-tree args)))
        (if (or return-error (*magit-git-debug*))
            (let ((log #f))
              (dynamic-wind
               (lambda () #f)
               (lambda ()
                 (let ((exit #f) (errmsg #f))
                   (set! log (make-nearby-temp-file "magit-stderr"))
                   (delete-file log)
                   (set! exit (magit-process-git (list #t log) args))
                   (when (or (> exit 0)
                             (eq? (*magit-git-debug*) 'include-success))
                     (when (file-exists-p log)
                       (with-temp-buffer
                         (insert-file-contents log)
                         (goto-char (point-max))
                         (set! errmsg
                               (cond
                                ((eq? return-error 'full)
                                 (let ((str (buffer-string)))
                                   (and (not (equal? str "")) str)))
                                ((procedure? (*magit-git-debug*))
                                 ((*magit-git-debug*) (buffer-string)))
                                (else (magit--locate-error-message))))
                         (when (*magit-git-debug*)
                           (parameterize ((*magit-git-debug* #f))
                             (with-current-buffer (magit-process-buffer #t)
                               (magit-process-finish-section
                                (magit-process-insert-section
                                 (default-directory) (magit-git-executable)
                                 (magit-process-git-arguments args)
                                 exit log 'magit-section-secondary-heading)
                                exit)))))
                       (cond ((not (*magit-git-debug*)) #f)
                             (errmsg (message "magit--git-insert: %S" errmsg))
                             ((zero? exit) #f)
                             (else (message "magit--git-insert: %s %s"
                                            "Git returned with exit-code"
                                            exit)))))
                   (or (and return-error errmsg)
                       exit)))
               (lambda ()
                 (ignore-errors (delete-file log)))))
            (magit-process-git (list #t #f) args))))

    (define (magit--locate-error-message)
      (goto-char (point-max))
      (and (run-hook-wrapped
            (*magit-process-error-message-regexps*)
            (llama re-search-backward % #f #t))
           (match-string-no-properties 1)))

    (define (magit-git-string . args)
      "Execute Git with ARGS, returning the first line of its output (stdout).
If the exit code isn't zero or if there is no output, then return nil.
Neither of these results is considered an error; if that is what you
want, then use `magit-git-string-ng' instead."
      (let ((args (flatten-tree args)))
        (magit--with-refresh-cache (cons (default-directory) args)
          (magit--with-temp-process-buffer
           (and (zero? (apply magit-git-insert args))
                (not (bobp))
                (begin
                  (goto-char (point-min))
                  (magit--eol-substring)))))))

    (define (magit-git-lines . args)
      "Execute Git with ARGS, returning its output as a list of lines.
Empty lines anywhere in the output are omitted.

If Git exits with a non-zero exit status, show a message and add
a section in the respective process buffer."
      (magit--with-temp-process-buffer
       (apply magit-git-insert args)
       (split-string (buffer-string) "\n" #t)))

    (define (magit-git-items . args)
      "Execute Git with ARGS, returning its null-separated output as a list.
Empty items anywhere in the output are omitted.

If Git exits with a non-zero exit status, show a message and add
a section in the respective process buffer."
      (magit--with-temp-process-buffer
       (apply magit-git-insert args)
       (split-string (buffer-string) "\0" #t)))

    (define (magit-git-wash washer . args)
      "Execute git with ARGS, inserting washed output at point.

First insert the raw output at point.  If there is no output, call
`magit-cancel-section'.  Otherwise temporarily narrow the buffer to
the inserted text, move to its beginning, and finally call function
WASHER with ARGS as its sole argument.

If git exits with a non-zero exit status, apply the `error' face to
the error message, instead of calling WASHER.  To instead cancel the
section use `magit--git-wash'."
      (apply magit--git-wash washer #t args))

    (define (magit--git-wash washer keep-error . args)
      "Execute git with ARGS, inserting washed output at point.

Like `magit-git-wash' but if KEEP-ERROR is nil and an error occurs, also
insert standard error.  If KEEP-ERROR is `wash-anyway', insert and wash
standard output even in case of an error."
      (let ((args (flatten-tree args)))
        (let ((beg (point))
              (exit (magit--git-insert (and keep-error 'full) args)))
          (when (stringp exit)
            (goto-char beg)
            (insert (magit--propertize-face exit 'error))
            (insert (if (bolp) "\n" "\n\n")))
          (if (= (point) beg)
              (magit-cancel-section)
              (begin
                (unless (bolp)
                  (insert "\n"))
                (when (or (equal? exit 0)
                          (eq? keep-error 'wash-anyway))
                  (save-restriction
                    (narrow-to-region beg (point))
                    (goto-char beg)
                    (funcall washer args))
                  (when (or (= (point) beg)
                            (= (point) (+ beg 1)))
                    (magit-cancel-section))
                  (magit-maybe-make-margin-overlay))))
          exit)))

    (define (magit-git-executable-find command)
      "Search for COMMAND in Git's exec path, falling back to `exec-path'.
Like `executable-find', return the absolute file name of the
executable."
      (or (locate-file command
                       (list (concat
                              (file-remote-p (default-directory))
                              (or (magit-git-string "--exec-path")
                                  (error "\"git --exec-path\" failed"))))
                       (*exec-suffixes*)
                       file-executable-p)
          (executable-find command #t)))

    ;;----------------------------------------------------------------
    ;; Git version - magit-git.el:754
    ;;------------------------------------------------------------------

    (define magit--git-version-regexp
      "\\`git version \\([0-9]+\\(\\.[0-9]+\\)\\{1,2\\}\\)")

    (define magit--host-git-version-cache #f)
    (set! magit--host-git-version-cache magit--host-git-version-cache)

    (define (magit-git-version>= n)
      "Return t if `magit-git-version's value is greater than or equal to N."
      (magit--version>= (magit-git-version) n))

    (define (magit-git-version< n)
      "Return t if `magit-git-version's value is smaller than N."
      (version< (magit-git-version) n))

    (define (magit-git-version)
      "Return the Git version used for `default-directory'.
Raise an error if Git cannot be found, if it exits with a
non-zero status, or the output does not have the expected
format."
      (magit--with-refresh-cache (list (default-directory))
        (let ((host (file-remote-p (default-directory))))
          ;; `(cdr (assoc host cache))' with the cache nil is nil in
          ;; Elisp; `assoc` here needs a real list, so the two nil arms
          ;; are explicit.
          (or (and magit--host-git-version-cache
                   (let ((hit (assoc host magit--host-git-version-cache)))
                     (and hit (cdr hit))))
              (magit--with-temp-process-buffer
               ;; "Unset global arguments for ancient Git versions."
               (parameterize ((magit-git-global-arguments '()))
                 (let* ((status (magit-process-git #t "version"))
                        (output (buffer-string)))
                   (cond
                    ((not (zero? status))
                     (display-warning
                      'magit
                      (format "%S\n\nRunning \"%s --version\" failed with output:\n\n%s"
                              (if host
                                  (format "Magit cannot find Git on host %S.\n
Check the value of `magit-remote-git-executable' using
`magit-debug-git-executable' and consult the info node
`(tramp)Remote programs'." host)
                                  "Magit cannot find Git.\n
Check the values of `magit-git-executable' and `exec-path'
using `magit-debug-git-executable'.")
                              (magit--git-executable)
                              output)))
                    ((save-match-data
                      (and (string-match magit--git-version-regexp output)
                           (let ((version (match-string-no-properties 1 output)))
                             (set! magit--host-git-version-cache
                                   (cons (cons host version)
                                         magit--host-git-version-cache))
                             version))))
                    (else
                     (error "Unexpected \"%s --version\" output: %S"
                            (magit--git-executable)
                            output))))))))))

    (define (magit-git-version-assert . rest)
      "Assert that the used Git version is greater than or equal to MINIMAL.
If optional MINIMAL is nil, compare with `magit--minimal-git'
instead.  Optional WHO if non-nil specifies what functionality
needs at least MINIMAL, otherwise it defaults to \"Magit\"."
      (let ((minimal (and (pair? rest) (car rest)))
            (who (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (when (magit-git-version< (or minimal magit--minimal-git))
          (let* ((host (file-remote-p (default-directory)))
                 (msg (format-spec
                       (if host "\
%w requires Git %m or greater, but on %h the version is %v.

If multiple Git versions are installed on the host, then the
problem might be that TRAMP uses the wrong executable.

Check the value of `magit-remote-git-executable' and consult
the info node `(tramp)Remote programs'.\n"
                           "\
%w requires Git %m or greater, but you are using %v.

If you have multiple Git versions installed, then check the
values of `magit-remote-git-executable' and `exec-path'.\n")
                       (list (cons #\w (or who "Magit"))
                             (cons #\m (or minimal magit--minimal-git))
                             (cons #\v (magit-git-version))
                             (cons #\h host)))))
            (display-warning 'magit msg ':error)))))

    (define (magit--safe-git-version)
      "Return the Git version used for `default-directory' or an error message."
      (magit--with-temp-process-buffer
       (parameterize ((magit-git-global-arguments '()))
         (let* ((status (magit-process-git #t "version"))
                (output (buffer-string)))
           (cond ((not (zero? status)) output)
                 ((save-match-data
                   (and (string-match magit--git-version-regexp output)
                        (match-string-no-properties 1 output))))
                 (else output))))))

    (define-command (magit-debug-git-executable)
      "Display a buffer with information about `magit-git-executable'.
Also include information about `magit-remote-git-executable'.
See info node `(magit)Debugging Tools' for more information."
      (interactive)
      (with-current-buffer (get-buffer-create "*magit-git-executable*")
        (pop-to-buffer (current-buffer))
        (erase-buffer)
        (insert (format "magit-remote-git-executable: %S\n"
                        (magit-remote-git-executable)))
        (insert (concat
                 (format "magit-git-executable: %S" (magit-git-executable))
                 (and (not (file-name-absolute-p (magit-git-executable)))
                      (format " [%S]" (executable-find (magit-git-executable))))
                 (format " (%s)\n" (magit--safe-git-version))))
        (insert (format "exec-path: %S\n" (exec-path)))
        (when-let ((diff (cl-set-difference
                          (seq-filter file-exists-p
                                      (remq #f (parse-colon-path
                                                (getenv "PATH"))))
                          (seq-filter file-exists-p
                                      (remq #f (exec-path)))
                          ':test file-equal-p)))
          (insert (format "  entries in PATH, but not in exec-path: %S\n" diff)))
        (dolist (execdir (exec-path))
          (insert (format "  %s (%s)\n" execdir
                          (car (file-attributes execdir))))
          (when (file-directory-p execdir)
            (dolist (exec (directory-files
                           execdir #t (concat
                                       "\\`git" (regexp-opt (*exec-suffixes*))
                                       "\\'")))
              (insert (format "    %s (%s)\n" exec
                              (magit--safe-git-version))))))))


    ;;----------------------------------------------------------------
    ;; Variables - magit-git.el:875
    ;;----------------------------------------------------------------

    (define (magit-config-get-from-cached-list key)
      ;; GNU Emacs's `magit-config-get-from-cached-list'
      ;; (`magit-git.el:877'). The C threads KEY through two
      ;; `replace-regexp-in-string' calls; `thread$' is a `let*' with
      ;; `$' for the threaded value here.
      ;;--------------------------------------------------------------
      (gethash
       (let* (($ key)
              ($ (replace-regexp-in-string "\\`[^.]+" downcase $ #t #t))
              ($ (replace-regexp-in-string "[^.]+\\'" downcase $ #t #t)))
         $)
       (magit--with-refresh-cache (cons (magit-toplevel) 'config)
         (let ((configs (make-hash-table ':test equal?)))
           (dolist (conf (magit-git-items "config" "--list" "-z"))
             (let* ((nl-pos (cl-position (char->integer #\newline) conf))
                    (key (%substring conf 0 nl-pos))
                    (val (if nl-pos
                             (%substring conf (+ 1 nl-pos))
                             "")))
               (puthash key (nconc (gethash key configs) (list val)) configs)))
           configs))))

    (define (magit-get . keys)
      "Return the value of the Git variable specified by KEYS."
      ;; GNU Emacs's `magit-get' (`magit-git.el:893'). Emacs's
      ;; `(car (last ...))' is nil for an empty answer because `(car
      ;; nil)' is nil; `car-safe' is the same answer here.
      ;;--------------------------------------------------------------
      (car-safe (last (apply magit-get-all keys))))

    (define (magit-get-all . keys)
      "Return all values of the Git variable specified by KEYS."
      ;; GNU Emacs's `magit-get-all' (`magit-git.el:897'). Emacs's
      ;; `let' evaluates ARG's init first - `(pop keys)' mutates the
      ;; argument list before KEY is joined - so the two are sequential
      ;; here too.
      ;;--------------------------------------------------------------
      (parameterize ((*magit-git-debug* #f))
        ;; `(setq keys ...)' answers the new value in Emacs; a Scheme
        ;; `set!' answers the unspecified value, so ARG is bound first.
        (let* ((arg (and (pair? keys)
                         (string-prefix-p "--" (car keys))
                         (car keys)))
               (keys (if arg (cdr keys) keys))
               (key (string-join keys ".")))
          (if (and (*magit--refresh-cache*) (not arg))
              (magit-config-get-from-cached-list key)
              (magit-git-items "config" arg "-z" "--get-all" "--include" key)))))

    (define (magit-get-boolean . keys)
      "Return the boolean value of the Git variable specified by KEYS.
Also see `magit-git-config-p'."
      ;; GNU Emacs's `magit-get-boolean' (`magit-git.el:911').
      ;;--------------------------------------------------------------
      (let* ((arg (and (pair? keys)
                       (string-prefix-p "--" (car keys))
                       (car keys)))
             (keys (if arg (cdr keys) keys))
             (key (string-join keys ".")))
        (equal? (if (*magit--refresh-cache*)
                    (car-safe (last (magit-config-get-from-cached-list key)))
                    (magit-git-str "config" arg "--bool" "--include" key))
                "true")))

    (define (magit-set value . keys)
      "Set the value of the Git variable specified by KEYS to VALUE."
      ;; GNU Emacs's `magit-set' (`magit-git.el:920').
      ;;--------------------------------------------------------------
      (let* ((arg (and (pair? keys)
                       (string-prefix-p "--" (car keys))
                       (car keys)))
             (keys (if arg (cdr keys) keys))
             (key (string-join keys ".")))
        (if value
            (magit-git-success "config" arg key value)
            (magit-git-success "config" arg "--unset" key))
        value))

    ;; GNU Emacs's `(gv-define-setter magit-get (val &rest keys)
    ;; `(magit-set ,val ,@keys))' (`magit-git.el:930') gives `setf' of
    ;; `(magit-get ...)' a setter. There is no `setf' in Scheme, so
    ;; nothing can reach it; a caller that wants it calls `magit-set'.

    (define (magit-set-all values . keys)
      "Set all values of the Git variable specified by KEYS to VALUES."
      ;; GNU Emacs's `magit-set-all' (`magit-git.el:933'). `magit-call-git'
      ;; is `magit-process.el''s; it arrives through a seam like the
      ;; other process entry points (see the seam block above).
      ;;--------------------------------------------------------------
      (let* ((arg (and (pair? keys)
                       (string-prefix-p "--" (car keys))
                       (car keys)))
             (keys (if arg (cdr keys) keys))
             (var (string-join keys ".")))
        (when (magit-get var)
          (magit-call-git "config" arg "--unset-all" var))
        (dolist (v values)
          (magit-call-git "config" arg "--add" var v))))

    ;;----------------------------------------------------------------
    ;; Repository - magit-git.el:944
    ;;----------------------------------------------------------------

    (define (magit--safe-default-directory . args)
      ;; GNU Emacs's `magit--safe-default-directory' (`magit-git.el:946'):
      ;; walk up from FILE (or `default-directory') to the first
      ;; directory that exists and can be searched; nil when the walk
      ;; reaches the root without finding one.
      ;;--------------------------------------------------------------
      (let ((file (if (pair? args) (car args) #f)))
        (call/cc
         (lambda (unsafe-default-dir)
           (let ((dir (file-name-as-directory
                       (expand-file-name (or file (default-directory)))))
                 (previous #f))
             (let loop ()
               (when (not (file-accessible-directory-p dir))
                 ;; Do not use file-name-parent-directory.
                 (set! dir (file-name-directory (directory-file-name dir)))
                 (when (equal? dir previous)
                   (unsafe-default-dir #f))
                 (set! previous dir)
                 (loop)))
             dir)))))

    (define-syntax magit--with-safe-default-directory
      ;; GNU Emacs's `magit--with-safe-default-directory'
      ;; (`magit-git.el:960'): bind `default-directory' to the safe
      ;; directory for FILE and run BODY, or answer nil.
      ;;
      ;; Emacs's `when-let' binds the buffer-local variable with `let'
      ;; (`specbind'); here the buffer-local is a slot, so the body runs
      ;; inside `call-with-buffer-local' - the tree's spelling of the
      ;; dynamic binding (see `subr-x.scm''s `with-buffer-local' note).
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ file body ...)
         (let ((safe-dir (magit--safe-default-directory file)))
           (if safe-dir
               (call-with-buffer-local 'default-directory safe-dir
                                       (lambda () body ...))
               #f)))))

    (define (magit-git-dir . args)
      "Like (expand-file-name PATH (magit-gitdir)) or just (magit-gitdir)."
      ;; GNU Emacs's `magit-git-dir' (`magit-git.el:966'), obsolete
      ;; since Magit 4.0.0. The C's `and$' is `and-let' over `$'.
      ;;--------------------------------------------------------------
      (let ((path (if (pair? args) (car args) #f)))
        (let (($ (magit-gitdir)))
          (and $ (if path (expand-file-name (convert-standard-filename path) $) $)))))

    (define (magit-gitdir . args)
      "Return the absolute and resolved path of the .git directory.

If the `GIT_DIR' environment variable is defined, return that.
Otherwise return the .git directory for DIRECTORY, or if that is
nil, then for `default-directory' instead.  If the directory is
not located inside a Git repository, then return nil.

For a linked worktree, the worktree-specific .git directory is returned
by default.  If COMMON is non-nil, return the `GIT_COMMON_DIR'
environment variable, if defined.  Otherwise return the common .git
directory, falling back to the main .git directory when DIRECTORY does
not belong to a linked worktree."
      ;; GNU Emacs's `magit-gitdir' (`magit-git.el:972').
      ;;
      ;; Emacs's outer `(let ((default-directory ...)) ...)' is the
      ;; buffer-local dynamic binding again - `call-with-buffer-local'.
      ;;--------------------------------------------------------------
      (let ((directory (if (pair? args) (car args) #f))
            (common (if (and (pair? args) (pair? (cdr args)))
                        (cadr args)
                        #f)))
        (call-with-buffer-local
         'default-directory (or directory (default-directory))
         (lambda ()
           (magit--with-refresh-cache (list (default-directory) 'magit-gitdir)
             (magit--with-safe-default-directory
              #f
              (and-let* ((dir (magit-rev-parse-safe
                               (if common "--git-common-dir" "--git-dir")))
                         (dir (file-name-as-directory
                               (magit-expand-git-file-name dir))))
                (if (file-remote-p dir)
                    dir
                  (concat (file-remote-p (default-directory)) dir)))))))))

    (define magit--separated-gitdirs '())
    ;; ^ GNU Emacs's `magit--separated-gitdirs' (`magit-git.el:997'):
    ;; "Alist of repository top-level directories and their separate
    ;; gitdirs." A plain variable - only `setq`-ed and read.

    (define (magit--record-separated-gitdir)
      ;; GNU Emacs's `magit--record-separated-gitdir'
      ;; (`magit-git.el:999').
      ;;--------------------------------------------------------------
      (let ((topdir (magit-toplevel))
            (gitdir (magit-gitdir)))
        ;; Kludge: git-annex converts submodule gitdirs to symlinks. See #3599.
        (when (file-symlink-p (directory-file-name gitdir))
          (set! gitdir (file-truename gitdir)))
        ;; We want to delete the entry for `topdir' here, rather than
        ;; within (unless ...), in case a "--separate-git-dir" repository
        ;; was switched to the standard structure (i.e., "topdir/.git/").
        (set! magit--separated-gitdirs
              (cl-delete topdir magit--separated-gitdirs
                         ':key car ':test equal?))
        (unless (equal? (file-name-as-directory (expand-file-name ".git" topdir))
                        gitdir)
          (set! magit--separated-gitdirs
                (cons (cons topdir gitdir) magit--separated-gitdirs)))))

(define (magit-toplevel . args)    
  "Return the absolute path to the toplevel of the current repository.    
    
From within the working tree or control directory of a repository    
return the absolute path to the toplevel directory of the working    
tree.  As a special case, from within a bare repository return the    
control directory instead.  When called outside a repository, return    
nil.    
    
When optional DIRECTORY is non-nil, return the toplevel for that    
directory, instead of the one for `default-directory'.    
    
Try to respect the option `find-file-visit-truename', i.e., when the    
value of that option is nil, avoid needlessly returning the truename.    
When a symlink to a sub-directory of the working tree is involved,    
or when called from within a sub-directory of the gitdir or from the    
toplevel of a gitdir, which itself is not located within the working    
tree, then it is not possible to avoid returning the truename."    
  ;; GNU Emacs's `magit-toplevel' (`magit-git.el:1013').    
  ;;    
  ;; **The C's `cond-let*' is written as `if'/`or'/`and' here.** A    
  ;; cond-let* binding clause is "each binding non-nil, then the body's    
  ;; value", and a plain clause is "test, then value" - exactly an `and`    
  ;; and an `or` over the same tests, which is how it was rebuilt after    
  ;; the cond-let* spelling of this one function went wrong twice. The    
  ;; order, the tests and the values are the C's. The bindings of    
  ;; `default-directory' are `call-with-buffer-local' as elsewhere.    
  ;;--------------------------------------------------------------    
  (let ((directory (if (pair? args) (car args) #f)))    
    (magit--with-refresh-cache    
        (cons (or directory (default-directory)) 'magit-toplevel)    
      (magit--with-safe-default-directory    
       directory    
       (let ((topdir (magit-rev-parse-safe "--show-toplevel")))    
         (if topdir    
             ;; [topdir ...] [topdir ...] (cond-let* ...)    
             (let ((topdir (magit-expand-git-file-name topdir)))    
               (or    
                ;; Always honor these settings.    
                (and (not (find-file-visit-truename))    
                     (not (getenv "GIT_WORK_TREE"))    
                     ;; "--show-cdup" is the relative path to the toplevel from    
                     ;; (file-truename default-directory).  Here we pretend it is    
                     ;; relative to `default-directory', and go to that directory.    
                     ;; Then we check whether "--show-toplevel" still returns the    
                     ;; same value and whether "--show-cdup" now is the empty    
                     ;; string.  If both is the case, then we are at the toplevel    
                     ;; of the same working tree, but also avoided needlessly    
                     ;; following any symlinks.    
                     (let ((cdup (magit-rev-parse-safe "--show-cdup")))    
                       (and cdup    
                            (let* ((updir (file-name-as-directory cdup))    
                                   (updir (if (file-name-absolute-p updir)    
                                              (concat (file-remote-p (default-directory))    
                                                      updir)    
                                              (expand-file-name updir)))    
                                   (updir->topdir    
                                    (call-with-buffer-local    
                                     'default-directory updir    
                                     (lambda ()    
                                       (and (string-equal    
                                             (magit-rev-parse-safe "--show-cdup") "")    
                                            (magit-rev-parse-safe    
                                             "--show-toplevel"))))))    
                              (and updir->topdir    
                                   (string-equal    
                                    (magit-expand-git-file-name updir->topdir)    
                                    topdir)    
                                   updir)))))    
                ;; The inner cond-let*'s plain clause.    
                (concat (file-remote-p (default-directory))    
                        (file-name-as-directory topdir))))    
             ;; [gitdir ...] [gitdir ...] (cond-let* ...)    
             (let ((gitdir (magit-rev-parse-safe "--git-dir")))    
               (if gitdir    
                   (let ((gitdir    
                          (file-name-as-directory    
                           (if (file-name-absolute-p gitdir)    
                               ;; We might have followed a symlink.    
                               (concat (file-remote-p (default-directory))    
                                       (magit-expand-git-file-name gitdir))    
                               (expand-file-name gitdir)))))    
                     (or    
                      ;; Return the linked working tree, if any.    
                      (let* ((link (expand-file-name "gitdir" gitdir))    
                             (wtree (and (file-exists-p link)    
                                         (magit-file-line link))))    
                        (and wtree    
                             ;; Ignore ".git/gitdir" files that result from a    
                             ;; Git bug.  This has long been fixed, but old    
                             ;; repository may still exist that contain such a    
                             ;; file.  See #2364.    
                             (not (equal? wtree ".git"))    
                             (file-name-directory    
                              (expand-file-name wtree (default-directory)))))    
                      ;; Keep the bare repo check after the linked working tree    
                      ;; check.  See #5636.    
                      (and (magit-bare-repo-p) gitdir)    
                      ;; The working directory may not be the parent    
                      ;; directory of .git if it was set up with    
                      ;; "git init --separate-git-dir".  See #2955.    
                      (let ((hit (rassoc gitdir magit--separated-gitdirs)))    
                        (and hit (car hit)))    
                      ;; We might be inside the nested gitdir of a submodule.    
                      (let ((parts (nreverse (file-name-split gitdir))))    
                        (and (equal? (nth 2 parts) "modules")    
                             (equal? (nth 3 parts) ".git")    
                             (call-with-buffer-local    
                              'default-directory    
                              (file-name-parent-directory gitdir)    
                              (lambda ()    
                                (let ((sub-top (magit-toplevel)))    
                                  (and sub-top    
                                       (call-with-buffer-local    
                                        'default-directory sub-top    
                                        (lambda ()    
                                          (let ((path    
                                                 (magit-git-string    
                                                  "config" "-f" ".gitmodules"    
                                                  (format    
                                                   "submodule.%s.path"    
                                                   (nth 1 parts)))))    
                                            (and path    
                                                 (call-with-buffer-local    
                                                  'default-directory    
                                                  (expand-file-name path)    
                                                  (lambda ()    
                                                    (and (file-equal-p    
                                                          (magit-gitdir) gitdir)    
                                                         (default-directory))))))))))))))    
                      ;; Step outside the control directory to enter the    
                      ;; working tree.    
                      (file-name-parent-directory gitdir))))    
                   #f)))))))    

    (define (magit--toplevel-safe)
      ;; GNU Emacs's `magit--toplevel-safe' (`magit-git.el:1135').
      ;;--------------------------------------------------------------
      (or (magit-toplevel)
          (magit--not-inside-repository-error)))

    (define-syntax magit-with-toplevel
      ;; GNU Emacs's `magit-with-toplevel' (`magit-git.el:1140'): run
      ;; BODY with `default-directory' bound to the repository's
      ;; toplevel, signaling when there is none. The buffer-local
      ;; binding is `call-with-buffer-local' (see
      ;; `magit--with-safe-default-directory' above).
      ;;--------------------------------------------------------------
      (syntax-rules ()
        ((_ body ...)
         (call-with-buffer-local 'default-directory (magit--toplevel-safe)
                                 (lambda () body ...)))))

    ;;----------------------------------------------------------------
    ;; Repository Predicates - magit-git.el:1144
    ;;----------------------------------------------------------------

    ;; GNU Emacs's three `define-error' forms (`magit-git.el:1146'):
    ;;
    ;;   (define-error 'magit-outside-git-repo "Not inside Git repository")
    ;;   (define-error 'magit-corrupt-git-config "Corrupt Git configuration")
    ;;   (define-error 'magit-git-executable-not-found
    ;;     "Git executable cannot be found")
    ;;
    ;; This tree has one error condition, so each signal below raises
    ;; `error' with the exact text Emacs renders for that condition and
    ;; its data (measured: "Not inside Git repository: \"/z\"", "Git
    ;; executable cannot be found: \"git\"", "Corrupt Git
    ;; configuration: \"/d: boom\"" - the data printed with `prin1').
    ;; A `condition-case' that catches one of the three by name is a
    ;; named departure wherever it occurs.

    (define (magit--assert-usable-git)
      ;; GNU Emacs's `magit--assert-usable-git' (`magit-git.el:1150').
      ;;--------------------------------------------------------------
      (if (not (executable-find (magit-git-executable) #t))
          (error "Git executable cannot be found: ~s" (magit-git-executable))
          (begin
            (parameterize
                ((*magit-git-debug*
                  (lambda (err)
                    (error "Corrupt Git configuration: ~s"
                           (format "~a: ~a" (default-directory) err)))))
              ;; This should always succeed unless there is a corrupt
              ;; config (or possibly a similarly severe failing state).
              (magit-git-string "config" "--default=_" "core.bare"))
            ;; Emacs's `if' has the C's trailing `nil' as a second else
            ;; form; Scheme's `if' takes one, so the else is a `begin'.
            #f)))

    (define (magit--not-inside-repository-error)
      ;; GNU Emacs's `magit--not-inside-repository-error'
      ;; (`magit-git.el:1166').
      ;;--------------------------------------------------------------
      (magit--assert-usable-git)
      (error "Not inside Git repository: ~s" (default-directory)))

    (define (magit-inside-gitdir-p . args)
      "Return t if `default-directory' is below the repository directory.
If it is below the working directory, then return nil.
If it isn't below either, then signal an error unless NOERROR
is non-nil, in which case return nil."
      ;; GNU Emacs's `magit-inside-gitdir-p' (`magit-git.el:1170').
      ;;--------------------------------------------------------------
      (let ((noerror (if (pair? args) (car args) #f)))
        (and (magit--assert-default-directory noerror)
             ;; Below a repository directory that is not located below the
             ;; working directory "git rev-parse --is-inside-git-dir" prints
             ;; "false", which is wrong.
             (let ((gitdir (magit-gitdir)))
               (cond (gitdir
                      (file-in-directory-p (default-directory) gitdir))
                     (noerror #f)
                     (else
                      (error "Not inside Git repository: ~s"
                             (default-directory))))))))

    (define (magit-inside-worktree-p . args)
      "Return t if `default-directory' is below a working directory.
If it is below the repository directory, then return nil.
If it isn't below either, then signal an error unless NOERROR
is non-nil, in which case return nil."
      ;; GNU Emacs's `magit-inside-worktree-p' (`magit-git.el:1184').
      ;; The C catches `magit-invalid-git-boolean' by name; here every
      ;; error is caught (named departure - the tree has one error
      ;; type), and `magit-git-true''s non-boolean signal is the one
      ;; that can occur.
      ;;--------------------------------------------------------------
      (let ((noerror (if (pair? args) (car args) #f)))
        (and (magit--assert-default-directory noerror)
             (guard (e (#t (if noerror
                               #f
                               (error "Not inside Git repository: ~s"
                                      (default-directory)))))
               (magit-rev-parse-true "--is-inside-work-tree")))))

    (cl-defgeneric magit-bare-repo-p (&optional noerror)
      "Return t if the current repository is bare.
If it is non-bare, then return nil.  If `default-directory'
isn't below a Git repository, then signal an error unless
NOERROR is non-nil, in which case return nil."
      ;; GNU Emacs's `magit-bare-repo-p' (`magit-git.el:1201'). The same
      ;; widened catch as `magit-inside-worktree-p'.
      ;;--------------------------------------------------------------
      (and (magit--assert-default-directory noerror)
           (guard (e (#t (if noerror
                             #f
                             (error "Not inside Git repository: ~s"
                                    (default-directory)))))
             (magit-rev-parse-true "--is-bare-repository"))))

    (define (magit--assert-default-directory . args)
      ;; GNU Emacs's `magit--assert-default-directory'
      ;; (`magit-git.el:1213'). Emacs signals `file-error' or
      ;; `file-missing' with the three-part data list; the renderings
      ;; are measured ("Running git in directory: Not a directory,
      ;; /x" / "...: No such file or directory, /x").
      ;;--------------------------------------------------------------
      (let ((noerror (if (pair? args) (car args) #f))
            (dir (default-directory)))
        (or (file-directory-p dir)
            (and (not noerror)
                 (let ((exists (file-exists-p dir)))
                   (error "Running git in directory: ~a, ~a"
                          (if exists "Not a directory"
                              "No such file or directory")
                          dir))))))

    (define (magit-git-repo-p directory . args)
      "Return t if DIRECTORY is a Git repository.
When optional NON-BARE is non-nil also return nil if DIRECTORY is
a bare repository."
      ;; GNU Emacs's `magit-git-repo-p' (`magit-git.el:1226').
      ;;--------------------------------------------------------------
      (let ((non-bare (if (pair? args) (car args) #f)))
        (and (file-directory-p directory) ; Avoid archives, see #3397.
             (or (file-regular-p (expand-file-name ".git" directory))
                 (file-directory-p (expand-file-name ".git" directory))
                 (and (not non-bare)
                      (file-regular-p (expand-file-name "HEAD" directory))
                      (file-directory-p (expand-file-name "refs" directory))
                      (file-directory-p (expand-file-name "objects" directory)))))))


    ;;----------------------------------------------------------------
    ;; File Predicates - magit-git.el:1191
    ;;----------------------------------------------------------------

    (define (magit-file-ignored-p file)
      ;; GNU Emacs's `magit-file-ignored-p' (`magit-git.el:1193').
      ;;--------------------------------------------------------------
      (magit-git-string "ls-files" "--others" "--ignored" "--exclude-standard"
                        "--" (magit-convert-filename-for-git file)))

    (define (magit-file-tracked-p file)
      ;; GNU Emacs's `magit-file-tracked-p' (`magit-git.el:1198').
      ;;--------------------------------------------------------------
      (magit-git-success "ls-files" "--error-unmatch"
                         "--" (magit-convert-filename-for-git file)))

    ;;----------------------------------------------------------------
    ;; File Lists - magit-git.el:1202
    ;;----------------------------------------------------------------

    (define (magit-list-files . args)
      ;; GNU Emacs's `magit-list-files' (`magit-git.el:1203').
      ;;--------------------------------------------------------------
      (magit-with-toplevel
        (apply magit-git-items "ls-files" "-z" args)))

    (define (magit-tracked-files . args)
      ;; GNU Emacs's `magit-tracked-files' (`magit-git.el:1207').
      ;;--------------------------------------------------------------
      (magit-list-files "--cached" args))

    (define (magit-untracked-files . args)
      "Return a list of untracked files.
If optional INCLUDE-IGNORED is non-nil, include ignored files.
If optional DIRECTORY is non-nil, then limit to that directory.
DIRECTORY can also be a list of files and directories."
      ;; GNU Emacs's `magit-untracked-files' (`magit-git.el:1210'). The
      ;; C's `##and' is `(llama and ...)'; `??' and `?!' are the
      ;; *integer* codes `aref' answers for a string in this tree (63
      ;; and 33), the same comparison the C makes.
      ;;--------------------------------------------------------------
      (let ((include-ignored (if (pair? args) (car args) #f))
            (directory (if (and (pair? args) (pair? (cdr args)))
                           (cadr args)
                           #f)))
        (magit-with-toplevel
          (seq-keep (llama and (memq (aref % 0) '(63 33))
                           (%substring % 3))
                    (magit-git-items "status" "-z" "--porcelain"
                                     (and include-ignored "--ignored")
                                     "--untracked-files=all"
                                     "--" directory)))))

    (define (magit--untracked-directories . args)
      "Return a list of directories containing only untracked files.
If optional INCLUDE-IGNORED is non-nil, consider ignored files.
If optional DIRECTORY is non-nil, then limit to that directory.
DIRECTORY can also be a list of files and directories."
      ;; GNU Emacs's `magit--untracked-directories' (`magit-git.el:1225').
      ;;--------------------------------------------------------------
      (let ((include-ignored (if (pair? args) (car args) #f))
            (directory (if (and (pair? args) (pair? (cdr args)))
                           (cadr args)
                           #f)))
        (magit-with-toplevel
          (seq-keep (llama and (memq (aref % 0) '(63 33))
                           (eqv? (aref % (- (%length %) 1)) 47)
                           (%substring % 3))
                    (magit-git-items "status" "-z" "--porcelain"
                                     (and include-ignored "--ignored")
                                     "--untracked-files=normal"
                                     "--" directory)))))

    ;; `magit-status.el''s defcustom, declared here because this library
    ;; reads it (`magit-list-untracked-files') and magit-status.scm -
    ;; which defines everything else about it - is above (a placement
    ;; departure; magit-status.scm imports and re-exports it).
    (define-custom magit-status-show-untracked-files #t
      "Whether to list untracked files in the status buffer.

- If nil, do not list any untracked files.
- If t, list untracked files, but if a directory does not contain any
  tracked files, then only list that directory, not the contained
  untracked files.
- If all, then list each individual untracked files.  This is can be
  very slow and is discouraged.

The corresponding values for the Git variable are \"no\", \"normal\"
and \"all\"."
      :package-version '(magit . "4.3.0")
      :group 'magit-status
      :type '(choice (const :tag "Do not list untracked files" nil)
                     (const :tag "List mixture of files and directories" t)
                     (const :tag "List individual files (slow)" all)))

    (define (magit-list-untracked-files . args)
      "Return a list of untracked files.

List files if `magit-status-show-untracked-files' is non-nil, but also
take the local value of Git variable `status.showUntrackedFiles' into
account.  The local value of the Lisp variable takes precedence over the
local value of the Git variable.  The global value of the Git variable
is always ignored.

See also `magit-untracked-files'."
      ;; GNU Emacs's `magit-list-untracked-files' (`magit-git.el:1238').
      ;;
      ;; Emacs's `(and (local-variable-p ...) magit-status-show-
      ;; untracked-files)' reads the variable *as the buffer sees it*;
      ;; here the buffer-local read is explicit, with the option's
      ;; global value (its parameter) as the default. `_` bindings are
      ;; cond-let's discard names.
      ;;--------------------------------------------------------------
      (let ((files (if (pair? args) (car args) #f)))
        (and-let*
            ((value (or (and (local-variable-p 'magit-status-show-untracked-files)
                             (buffer-local-value
                              (current-buffer)
                              'magit-status-show-untracked-files))
                        (pcase (magit-get "--local" "status.showUntrackedFiles")
                          ((or "no" "off" "false" "0") 'no)
                          ((or "yes" "on" "true" "1") #t)
                          ("all" 'all))
                        (magit-status-show-untracked-files)))
             (_ (not (eq? value 'no))))
          (seq-keep (llama and (eqv? (aref % 0) 63)
                           (%substring % 3))
                    (apply magit-git-items "status" "-z" "--porcelain"
                           (format "--untracked-files=%s"
                                   (if (eq? value 'all) "all" "normal"))
                           "--" (or files '()))))))

    (define (magit-ignored-files . args)
      ;; GNU Emacs's `magit-ignored-files' (`magit-git.el:1263').
      ;;--------------------------------------------------------------
      (magit-list-files "--others" "--ignored" "--exclude-standard" args))

    (define (magit-modified-files . args)
      ;; GNU Emacs's `magit-modified-files' (`magit-git.el:1266').
      ;;--------------------------------------------------------------
      (let ((nomodules (if (pair? args) (car args) #f))
            (files (if (and (pair? args) (pair? (cdr args)))
                       (cadr args)
                       #f)))
        (magit-git-items "diff-index" "-z" "--name-only"
                         ;; Work around a bug in Git v2.46.0. See #5212 and #5221.
                         (if nomodules "--ignore-submodules" "--submodule=short")
                         (magit-headish) "--" files)))

    (define (magit-unstaged-files . args)
      ;; GNU Emacs's `magit-unstaged-files' (`magit-git.el:1275').
      ;;--------------------------------------------------------------
      (let ((nomodules (if (pair? args) (car args) #f))
            (files (if (and (pair? args) (pair? (cdr args)))
                       (cadr args)
                       #f)))
        (magit-git-items "diff-files" "-z" "--name-only" "--diff-filter=u"
                         ;; Work around a bug in Git v2.46.0. See #5212 and #5221.
                         (if nomodules "--ignore-submodules" "--submodule=short")
                         "--" files)))

    (define (magit-staged-files . args)
      ;; GNU Emacs's `magit-staged-files' (`magit-git.el:1284').
      ;;--------------------------------------------------------------
      (let ((nomodules (if (pair? args) (car args) #f))
            (files (if (and (pair? args) (pair? (cdr args)))
                       (cadr args)
                       #f)))
        (magit-git-items "diff-index" "-z" "--name-only" "--cached"
                         ;; Work around a bug in Git v2.46.0. See #5212 and #5221.
                         (if nomodules "--ignore-submodules" "--submodule=short")
                         (magit-headish) "--" files)))

    (define (magit-binary-files . args)
      ;; GNU Emacs's `magit-binary-files' (`magit-git.el:1293').
      ;;--------------------------------------------------------------
      (seq-keep (llama and (string-match "^-\t-\t\\(.+\\)" %)
                       (match-string-no-properties 1 %))
                (apply magit-git-items
                       "diff" "-z" "--numstat" "--ignore-submodules"
                       args)))

    (define (magit-unmerged-files)
      ;; GNU Emacs's `magit-unmerged-files' (`magit-git.el:1301').
      ;;--------------------------------------------------------------
      (magit-git-items "diff-files" "-z" "--name-only" "--diff-filter=U"))

    (define (magit-stashed-files stash)
      ;; GNU Emacs's `magit-stashed-files' (`magit-git.el:1305').
      ;;--------------------------------------------------------------
      (magit-git-items "stash" "show" "-z" "--name-only" stash))

    (define (magit-removed-files)
      ;; GNU Emacs's `magit-removed-files' (`magit-git.el:1309'). The
      ;; C's `sort' is `fns.c''s, ported for this pass; `string<' is
      ;; `subr.el''s alias of `string-lessp' and sits with it.
      ;;--------------------------------------------------------------
      (seq-difference (delete-consecutive-dups
                       (sort (magit-git-items "log" "-z" "--format="
                                              "--name-only" "--diff-filter=D")
                             string<))
                      (magit-list-files)))

    (define (magit-skip-worktree-files . args)
      ;; GNU Emacs's `magit-skip-worktree-files' (`magit-git.el:1317').
      ;;--------------------------------------------------------------
      (seq-keep (llama and (eqv? (aref % 0) 83)   ; ?S
                       (%substring % 2))
                (magit-list-files "-t" args)))

    (define (magit-assume-unchanged-files . args)
      ;; GNU Emacs's `magit-assume-unchanged-files' (`magit-git.el:1324').
      ;; The codes are Emacs's characters as integers: ?h ?s ?m ?r ?c ?k.
      ;;--------------------------------------------------------------
      (seq-keep (llama and (memq (aref % 0) '(104 115 109 114 99 107))
                       (%substring % 2))
                (magit-list-files "-v" args)))

    (define (magit-revision-files rev)
      ;; GNU Emacs's `magit-revision-files' (`magit-git.el:1331').
      ;;--------------------------------------------------------------
      (magit-git-items "ls-tree" "-z" "--full-tree" "-r" "--name-only" rev))

    (define (magit-revision-directories rev)
      "List directories that contain a tracked file in revision REV."
      ;; GNU Emacs's `magit-revision-directories' (`magit-git.el:1335').
      ;;--------------------------------------------------------------
      (mapcar file-name-as-directory
              (magit-git-items "ls-tree" "-z" "--full-tree" "-r" "-d" "--name-only"
                               rev)))

    (define (magit-changed-files rev-or-range . args)
      "Return list of files the have changed between two revisions.
If OTHER-REV is non-nil, REV-OR-RANGE should be a revision, not a
range.  Otherwise, it can be any revision or range accepted by
\"git diff\" (i.e., <rev>, <revA>..<revB>, or <revA>...<revB>)."
      ;; GNU Emacs's `magit-changed-files' (`magit-git.el:1341').
      ;;--------------------------------------------------------------
      (let ((other-rev (if (pair? args) (car args) #f)))
        (magit-with-toplevel
          (magit-git-items "diff" "-z" "--name-only" rev-or-range other-rev))))

    (define (magit-renamed-files revA revB)
      ;; GNU Emacs's `magit-renamed-files' (`magit-git.el:1349'). The
      ;; C's `pcase-lambda' backs a ``(,_status ,fileA ,fileB)'' list
      ;; pattern; `seq-partition' is `seq.el:540''s.
      ;;--------------------------------------------------------------
      (mapcar (pcase-lambda (`(,_status ,fileA ,fileB))
                (cons fileA fileB))
              (seq-partition (magit-git-items "diff" "-z" "--name-status"
                                              "--find-renames"
                                              "--diff-filter=R" revA revB)
                             3)))

    ;;----------------------------------------------------------------
    ;; File Names - magit-git.el:1361
    ;;----------------------------------------------------------------

    (define (magit-file-relative-name . args)
      "Return the path of FILE relative to the repository root.

If optional FILE is nil or omitted, return the relative path of
the file being visited in the current buffer, if any, else nil.
If the file is not inside a Git repository, then return nil.

If TRACKED is non-nil, return the path only if it matches a
tracked file."
      ;; GNU Emacs's `magit-file-relative-name' (`magit-git.el:1363').
      ;; `magit-buffer-file-name' is `magit-mode.el''s function and
      ;; arrives through a seam (see the seam block above).
      ;;--------------------------------------------------------------
      (let ((file (if (pair? args) (car args) #f))
            (tracked (if (and (pair? args) (pair? (cdr args)))
                         (cadr args)
                         #f)))
        (with-current-buffer (or (buffer-base-buffer) (current-buffer))
          (and-let* ((file (or file
                               (magit-buffer-file-name)
                               (and (derived-mode-p 'dired-mode)
                                    (default-directory))))
                     (dir (magit-toplevel
                           (magit--safe-default-directory
                            (file-name-parent-directory file))))
                     (_ (or (not tracked)
                            (magit-file-tracked-p file))))
            (file-relative-name file dir)))))

    (define (magit--rev-file-name file rev other-rev)
      "For FILE, potentially renamed between REV and OTHER-REV, return name in REV.
Return nil, if FILE appears neither in REV nor OTHER-REV,
or if no rename is detected."
      ;; GNU Emacs's `magit--rev-file-name' (`magit-git.el:1381').
      ;;--------------------------------------------------------------
      (or (car-safe (member file (magit-revision-files rev)))
          (let (($ (magit-renamed-files rev other-rev)))
            (and $ (car-safe (rassoc file $))))))

    (define (magit-expand-git-file-name filename)
      ;; GNU Emacs's `magit-expand-git-file-name' (`magit-git.el:1389').
      ;;
      ;; The Cygwin arm is dead on this platform: `magit-cygwin-mount-
      ;; points'' standard is nil (the C's own `and' never reaches the
      ;; `cl-assoc'), and only a Windows user sets it. It is written
      ;; out whole so the table is complete.
      ;;--------------------------------------------------------------
      (unless (file-name-absolute-p filename)
        (set! filename (expand-file-name filename)))
      (if-let ((cyg:win (and (not (file-remote-p (default-directory))) ; see #4976
                             (cl-assoc filename (magit-cygwin-mount-points)
                                       ':test (llama string-prefix-p %2 %1)))))
          (concat (cdr cyg:win)
                  (%substring filename (%length (car cyg:win))))
          filename))

    (define (magit-convert-filename-for-git filename)
      "Convert FILENAME so that it can be passed to git.
1. If it is a absolute filename, then pass it through
   `expand-file-name' to replace things such as \"~/\" that
   Git does not understand.
2. If it is a remote filename, then remove the remote part.
3. Deal with an `windows-nt' Emacs vs. Cygwin Git incompatibility."
      ;; GNU Emacs's `magit-convert-filename-for-git'
      ;; (`magit-git.el:1398'). The C's `cond-let' clauses are a plain
      ;; `cond` here: the binding clauses' tests *are* their values.
      ;;--------------------------------------------------------------
      (cond
       ((not (file-name-absolute-p filename))
        filename)
       ((let ((cyg:win (cl-rassoc filename (magit-cygwin-mount-points)
                                  ':test (llama string-prefix-p %2 %1))))
          (and cyg:win
               (concat (car cyg:win)
                       (%substring filename (%length (cdr cyg:win)))))))
       (else
        (let ((expanded (expand-file-name filename)))
          (or (file-remote-p expanded 'localname)
              expanded)))))

    (define (magit-decode-git-path path)
      ;; GNU Emacs's `magit-decode-git-path' (`magit-git.el:1413'):
      ;; git's C-quoted path (`"\303\251"'-style octal escapes)
      ;; decoded to the process's coding system.
      ;;
      ;; `decode-coding-string' here answers a `u32vector' of code
      ;; points, not a string (the eight-bit-character rule), so the
      ;; answer is converted back with the buffer-text helper that
      ;; renders byte characters as U+FFFD. `(read path)' is
      ;; `read-from-string''s object: the tree's reader is Scheme's,
      ;; whose octal escapes produce the same code points.
      ;;--------------------------------------------------------------
      (if (eqv? (aref path 0) 34)          ; ?\"
          (let* ((datum (car (read-from-string path)))
                 (bytes (apply bytevector
                               (map char->integer (string->list datum))))
                 (decoded
                  (decode-coding-string
                   bytes
                   (or (magit-git-output-coding-system)
                       (car *default-process-coding-system*)))))
            (list->string (map code-point->char (u32vector->list decoded))))
          path))

    ;;----------------------------------------------------------------
    ;; File Miscellaneous - magit-git.el:1423
    ;;----------------------------------------------------------------

    (define (magit-file-at-point . args)
      ;; GNU Emacs's `magit-file-at-point' (`magit-git.el:1425').
      ;;--------------------------------------------------------------
      (let ((expand (if (pair? args) (car args) #f))
            (assert (if (and (pair? args) (pair? (cdr args)))
                        (cadr args)
                        #f)))
        (cond-let
          (#(file (magit-section-case
                    (file (oref it value))
                    (hunk (magit-section-parent-value it))))
           (if expand
               (expand-file-name file (magit-toplevel))
               file))
          (assert
           (user-error "No file at point")))))

    (define (magit-current-file)
      ;; GNU Emacs's `magit-current-file' (`magit-git.el:1436').
      ;; `magit-buffer-log-files' is a `magit-mode.el' buffer-local.
      ;;--------------------------------------------------------------
      (or (magit-file-relative-name)
          (magit-file-at-point)
          (and (derived-mode-p 'magit-log-mode)
               (car-safe (buffer-local-value (current-buffer)
                                             'magit-buffer-log-files)))))

    (define (magit-file-status . args)
      ;; GNU Emacs's `magit-file-status' (`magit-git.el:1441').
      ;;
      ;; The C's `(cond (TEST ...) ((push ...)))' second clause is a
      ;; test whose value is the push - always non-nil - which is an
      ;; `if'/`else' here. The `while' is a named loop.
      ;;--------------------------------------------------------------
      (magit--with-temp-process-buffer
        (save-excursion (apply magit-git-insert "status" "-z" args))
        (let ((pos (point)) (status '()))
          (let loop ()
            (when (> (skip-chars-forward "[:print:]") 0)
              ;; Emacs's `char-after' answers an *integer* character, and
              ;; the C compares it with `?R'/`?C' and stores it as is;
              ;; this tree's `char-after' answers a character object, so
              ;; the two are converted here to keep the answer's shape
              ;; Emacs's (a list of (FILE FILE2 X Y)).
              (let ((x (let ((c (char-after pos)))
                         (and c (char->integer c))))
                    (y (let ((c (char-after (+ 1 pos))))
                         (and c (char->integer c))))
                    (file (buffer-substring (+ pos 3) (point))))
                (forward-char)
                (if (memv x (list 82 67))
                    (begin
                      (set! pos (point))
                      (skip-chars-forward "[:print:]")
                      (set! status
                            (cons (list file (buffer-substring pos (point)) x y)
                                  status))
                      (forward-char))
                    (set! status (cons (list file #f x y) status))))
              (set! pos (point))
              (loop)))
          status)))

    ;;----------------------------------------------------------------
    ;; Blobs - magit-git.el:1471
    ;;----------------------------------------------------------------

    (define (magit-blob-p obj)
      ;; GNU Emacs's `magit-blob-p' (`magit-git.el:1473').
      ;;--------------------------------------------------------------
      (equal? (magit-object-type obj) "blob"))

    (define (magit-blob-oid rev file)
      ;; GNU Emacs's `magit-blob-oid' (`magit-git.el:1477').
      ;;--------------------------------------------------------------
      (cond-let
        ((equal? rev "{index}")
         (let ((stage (car-safe (magit--file-index-stages file))))
           (and stage (cadr stage))))
        ;; --object-only and --format were only added in Git v2.36.0.
        (#(out (magit-git-string "ls-tree" "--full-tree" rev "--"
                                 (magit-convert-filename-for-git file)))
         (nth 2 (split-string out "[ \t]")))))

    (define (magit--file-index-stages file)
      ;; GNU Emacs's `magit--file-index-stages' (`magit-git.el:1488').
      ;;--------------------------------------------------------------
      (mapcar (llama split-string % " ")
              (magit-git-lines "ls-files" "--stage" "--"
                               (magit-convert-filename-for-git file))))

    (define (magit--insert-blob-contents obj file)
      ;; GNU Emacs's `magit--insert-blob-contents' (`magit-git.el:1493').
      ;;--------------------------------------------------------------
      (parameterize ((*coding-system-for-read*
                      (or (*coding-system-for-read*) 'undecided)))
        (if (magit-blob-p obj)
            (magit-git-insert "cat-file" "blob" obj)
            (magit-git-insert "cat-file" "-p"
                              (if (equal? obj "{index}")
                                  (concat ":" file)
                                  (concat obj ":" file))))
        (set!buffer-file-coding-system (current-buffer) (*last-coding-system-used*))
        #f))

    ;;----------------------------------------------------------------
    ;; Predicates - magit-git.el:1507
    ;;----------------------------------------------------------------

    (define (magit-no-commit-p)
      "Return t if there is no commit in the current Git repository."
      ;; GNU Emacs's `magit-no-commit-p' (`magit-git.el:1509').
      ;;--------------------------------------------------------------
      (not (magit-rev-verify "HEAD")))

    (define (magit-merge-commit-p commit)
      "Return t if COMMIT is a merge commit."
      ;; GNU Emacs's `magit-merge-commit-p' (`magit-git.el:1514').
      ;;--------------------------------------------------------------
      (length> (magit-commit-parents commit) 1))

    (define (magit-anything-staged-p . args)
      "Return t if there are any staged changes.
If optional FILES is non-nil, then only changes to those files
are considered."
      ;; GNU Emacs's `magit-anything-staged-p' (`magit-git.el:1518').
      ;; The C's `&optional ignore-submodules &rest files' is a rest
      ;; list whose first element is the optional.
      ;;--------------------------------------------------------------
      (let ((ignore-submodules (if (pair? args) (car args) #f))
            (files (if (pair? args) (cdr args) '())))
        ;; The "--submodule=short" is needed to work around a bug in Git v2.46.0
        ;; and v2.46.1.  See #5212 and #5221.
        (apply magit-git-failure "diff" "--quiet" "--cached"
               (if ignore-submodules
                   "--ignore-submodules"
                   "--submodule=short")
               "--" files)))

    (define (magit-anything-unstaged-p . args)
      "Return t if there are any unstaged changes.
If optional FILES is non-nil, then only changes to those files
are considered."
      ;; GNU Emacs's `magit-anything-unstaged-p' (`magit-git.el:1532').
      ;;--------------------------------------------------------------
      (let ((ignore-submodules (if (pair? args) (car args) #f))
            (files (if (pair? args) (cdr args) '())))
        (apply magit-git-failure "diff" "--quiet"
               (if ignore-submodules
                   "--ignore-submodules"
                   ;; Work around a bug in Git v2.46.0. See #5212 and #5221.
                   "--submodule=short")
               "--" files)))

    (define (magit-anything-modified-p . args)
      "Return t if there are any staged or unstaged changes.
If optional FILES is non-nil, then only changes to those files
are considered."
      ;; GNU Emacs's `magit-anything-modified-p' (`magit-git.el:1546').
      ;;--------------------------------------------------------------
      (let ((ignore-submodules (if (pair? args) (car args) #f))
            (files (if (pair? args) (cdr args) '())))
        (or (apply magit-anything-staged-p ignore-submodules files)
            (apply magit-anything-unstaged-p ignore-submodules files))))

    (define (magit-anything-unmerged-p . files)
      "Return t if there are any merge conflicts.
If optional FILES is non-nil, then only conflicts in those files
are considered."
      ;; GNU Emacs's `magit-anything-unmerged-p' (`magit-git.el:1557').
      ;;--------------------------------------------------------------
      (and (magit-git-string "ls-files" "--unmerged" files) #t))

    (define (magit-module-worktree-p module)
      ;; GNU Emacs's `magit-module-worktree-p' (`magit-git.el:1565').
      ;;--------------------------------------------------------------
      (magit-with-toplevel
        (file-exists-p (expand-file-name ".git" module))))

    (define (magit-module-no-worktree-p module)
      ;; GNU Emacs's `magit-module-no-worktree-p' (`magit-git.el:1570').
      ;;--------------------------------------------------------------
      (not (magit-module-worktree-p module)))

    (define (magit-ignore-submodules-p . args)
      ;; GNU Emacs's `magit-ignore-submodules-p' (`magit-git.el:1574').
      ;; `magit-buffer-diff-args' is a `magit-mode.el' buffer-local.
      ;;--------------------------------------------------------------
      (let ((return-argument (if (pair? args) (car args) #f)))
        (or (and-let* ((arg (cl-find-if
                             (llama string-prefix-p "--ignore-submodules" %)
                             (or (buffer-local-value (current-buffer)
                                                     'magit-buffer-diff-args)
                                 '())))
                       (_ (not (equal? arg "--ignore-submodules=none"))))
              arg)
            (and-let* ((val (magit-get "diff.ignoreSubmodules"))
                       (_ (not (equal? val "none"))))
              (if return-argument
                  (concat "--ignore-submodules=" val)
                  (concat "diff.ignoreSubmodules=" val))))))

    ;;----------------------------------------------------------------
    ;; Revisions and References - magit-git.el:1541
    ;;----------------------------------------------------------------

    (define (magit-rev-parse . args)
      "Execute \"git rev-parse ARGS\", returning first line of output.
If there is no output, return nil."
      ;; GNU Emacs's `magit-rev-parse' (`magit-git.el:1543').
      ;;--------------------------------------------------------------
      (apply magit-git-string "rev-parse" args))

    (define (magit-rev-parse-safe . args)
      "Execute \"git rev-parse ARGS\", returning first line of output.
If there is no output, return nil.  Like `magit-rev-parse' but
ignore `magit-git-debug'."
      ;; GNU Emacs's `magit-rev-parse-safe' (`magit-git.el:1549').
      ;;--------------------------------------------------------------
      (apply magit-git-str "rev-parse" args))

    (define (magit-rev-parse-true . args)
      "Execute \"git rev-parse ARGS\", returning t if it prints \"true\".
If it prints \"false\", then return nil.  For any other output
signal an error."
      ;; GNU Emacs's `magit-rev-parse-true' (`magit-git.el:1555').
      ;;--------------------------------------------------------------
      (magit-git-true "rev-parse" args))

    (define (magit-rev-parse-false . args)
      "Execute \"git rev-parse ARGS\", returning t if it prints \"false\".
If it prints \"true\", then return nil.  For any other output
signal an error."
      ;; GNU Emacs's `magit-rev-parse-false' (`magit-git.el:1561').
      ;;--------------------------------------------------------------
      (magit-git-false "rev-parse" args))

    (define (magit-rev-parse-p . args)
      "Execute \"git rev-parse ARGS\", returning t if it prints \"true\".
Return t if the first (and usually only) output line is the
string \"true\", otherwise return nil."
      ;; GNU Emacs's `magit-rev-parse-p' (`magit-git.el:1567').
      ;;--------------------------------------------------------------
      (equal? (apply magit-git-str "rev-parse" args) "true"))

    (define (magit-rev-verify rev)
      ;; GNU Emacs's `magit-rev-verify' (`magit-git.el:1573').
      ;;--------------------------------------------------------------
      (magit-git-string "rev-parse" "--verify" rev))

    (define (magit-commit-p rev)
      "Return non-nil if REV can be dereferences as a commit.
Otherwise return nil.  Use `magit-commit-oid' if you actually need
the oid; eventually this function will return t instead of the oid,
as it currently does for backward compatibility."
      ;; GNU Emacs's `magit-commit-p' (`magit-git.el:1577').
      ;;--------------------------------------------------------------
      ;; TODO Return t instead of the oid.
      (magit-rev-verify (magit--rev-dereference rev)))

    (define (magit-commit-oid rev . args)
      "Return commit oid for REV if it can be dereferences as a commit.
Otherwise signal an error, or return nil, if optional NOERROR is non-nil."
      ;; GNU Emacs's `magit-commit-oid' (`magit-git.el:1585').
      ;;--------------------------------------------------------------
      (let ((noerror (if (pair? args) (car args) #f)))
        (cond ((magit-rev-verify (magit--rev-dereference rev)))
              (noerror #f)
              (else (error "~a cannot be dereferenced as a commit" rev)))))

    (define (magit--rev-dereference rev)
      "Return a rev that forces Git to interpret REV as a commit.
Do so by appending \"^{commit}\"; see \"--verify\" in git-rev-parse(1).
However, if REV is nil or has the form \":/TEXT\", return REV itself."
      ;; GNU Emacs's `magit--rev-dereference' (`magit-git.el:1593').
      ;;--------------------------------------------------------------
      (cond ((not rev) #f)
            ((string-prefix-p ":/" rev) rev)
            (else (concat rev "^{commit}"))))


    (define (magit-merge-base a b . args)
      "Return the merge-base of commits A and B.
Optional ARGS are additional argument to \"git merge-base\"."
      ;; GNU Emacs's `magit-merge-base' (`magit-git.el:1599').
      ;;--------------------------------------------------------------
      (magit-git-string "merge-base" args a b))

    (define (magit-rev-ancestor-p a b)
      "Return non-nil if commit A is an ancestor of commit B."
      ;; GNU Emacs's `magit-rev-ancestor-p' (`magit-git.el:1603').
      ;;--------------------------------------------------------------
      (magit-git-success "merge-base" "--is-ancestor" a b))

    (define (magit-rev-equal a b)
      "Return t if there are no differences between the commits A and B."
      ;; GNU Emacs's `magit-rev-equal' (`magit-git.el:1607').
      ;;--------------------------------------------------------------
      (magit-git-success "diff" "--quiet" a b))

    (define (magit-rev-eq a b)
      "Return t if A and B refer to the same commit."
      ;; GNU Emacs's `magit-rev-eq' (`magit-git.el:1611').
      ;;--------------------------------------------------------------
      (and-let ((a (magit-commit-oid a #t))
                (b (magit-commit-oid b #t)))
        (equal? a b)))

    (define (magit-rev-head-p rev)
      "Return t if REV can be dereferences as the `HEAD' commit."
      ;; GNU Emacs's `magit-rev-head-p' (`magit-git.el:1617').
      ;;--------------------------------------------------------------
      (or (equal? rev "HEAD")
          (magit-rev-eq rev "HEAD")))

    (define (magit-rev-author-p rev)
      "Return t if the user is the author of REV.
More precisely return t if `user.name' is equal to the author
name of REV and/or `user.email' is equal to the author email
of REV."
      ;; GNU Emacs's `magit-rev-author-p' (`magit-git.el:1622').
      ;;--------------------------------------------------------------
      (or (equal? (magit-get "user.name") (magit-rev-format "%an" rev))
          (equal? (magit-get "user.email") (magit-rev-format "%ae" rev))))

    (define (magit-rev-name rev . args)
      "Return a symbolic name for REV using `git-name-rev'.

PATTERN can be used to limit the result to a matching ref.  Unless
NOT-ANCHORED is non-nil, the beginning of the ref must match PATTERN.
An anchored lookup is done using the arguments \"--exclude=*/<PATTERN>\"
and \"--exclude=*/HEAD\", in addition to \"--refs=<PATTERN>\"."
      ;; GNU Emacs's `magit-rev-name' (`magit-git.el:1630').
      ;;--------------------------------------------------------------
      (let ((pattern (if (pair? args) (car args) #f))
            (not-anchored (if (and (pair? args) (pair? (cdr args)))
                              (cadr args)
                              #f)))
        (magit-git-string "name-rev" "--name-only" "--no-undefined"
                          (and pattern (concat "--refs=" pattern))
                          (and pattern
                               (not not-anchored)
                               (list "--exclude=*/HEAD"
                                     (concat "--exclude=*/" pattern)))
                          rev)))

    (define (magit-rev-branch rev)
      ;; GNU Emacs's `magit-rev-branch' (`magit-git.el:1645').
      ;;--------------------------------------------------------------
      (let (($ (magit-rev-name rev "refs/heads/*")))
        (and $ (and (not (string-match-p "[~^]" $)) $))))

    (define (magit-rev-fixup-target rev)
      ;; GNU Emacs's `magit-rev-fixup-target' (`magit-git.el:1649').
      ;;--------------------------------------------------------------
      (let ((msg (magit-rev-format "%s" rev)))
        (save-match-data
          (and (string-match "\\`\\(squash!\\|fixup!\\|amend!\\) \\(.+\\)" msg)
               (magit-rev-format
                "%h" (format "%s^{/^%s}" rev
                             (magit--ext-regexp-quote
                              (match-string-no-properties 2 msg))))))))

    (define (magit-get-shortname rev)
      ;; GNU Emacs's `magit-get-shortname' (`magit-git.el:1659').
      ;;--------------------------------------------------------------
      (let* ((fn (apply-partially magit-rev-name rev))
             (name (or (fn "refs/tags/*")
                       (fn "refs/heads/*")
                       (fn "refs/remotes/*"))))
        (cond ((not name)
               (magit-rev-parse "--short" rev))
              ((string-match "^\\(?:tags\\|remotes\\)/\\(.+\\)" name)
               (if (magit-ref-ambiguous-p
                    (match-string-no-properties 1 name))
                   name
                   (match-string-no-properties 1 name)))
              (else (magit-ref-maybe-qualify name)))))

    (define (magit-name-branch rev . args)
      ;; GNU Emacs's `magit-name-branch' (`magit-git.el:1670').
      ;;--------------------------------------------------------------
      (let ((lax (if (pair? args) (car args) #f)))
        (or (magit-name-local-branch rev)
            (magit-name-remote-branch rev)
            (and lax (or (magit-name-local-branch rev #t)
                         (magit-name-remote-branch rev #t))))))

    (define (magit-name-local-branch rev . args)
      ;; GNU Emacs's `magit-name-local-branch' (`magit-git.el:1676').
      ;;--------------------------------------------------------------
      (let ((lax (if (pair? args) (car args) #f)))
        (let (($ (magit-rev-name rev "refs/heads/*")))
          (and $ (and (or lax (not (string-match-p "[~^]" $))) $)))))

    (define (magit-name-remote-branch rev . args)
      ;; GNU Emacs's `magit-name-remote-branch' (`magit-git.el:1680').
      ;;--------------------------------------------------------------
      (let ((lax (if (pair? args) (car args) #f)))
        (let (($ (magit-rev-name rev "refs/remotes/*")))
          (and $ (and (or lax (not (string-match-p "[~^]" $)))
                      (%substring $ 8))))))

    (define (magit-name-tag rev . args)
      ;; GNU Emacs's `magit-name-tag' (`magit-git.el:1685'). The C's
      ;; `and-let' body is a `progn' (cond-let's `and-let' takes one
      ;; body form), and `(substring name 0 -2)' is `%substring' -
      ;; Guile's `substring' has no negative indices.
      ;;--------------------------------------------------------------
      (let ((lax (if (pair? args) (car args) #f)))
        (and-let ((name (magit-rev-name rev "refs/tags/*")))
          (begin
            (when (string-suffix-p "^0" name)
              (set! name (%substring name 0 -2)))
            (and (or lax (not (string-match-p "[~^]" name)))
                 (%substring name 5))))))

    (define (magit-ref-abbrev refname)
      "Return an unambiguous abbreviation of REFNAME."
      ;; GNU Emacs's `magit-ref-abbrev' (`magit-git.el:1693').
      ;;--------------------------------------------------------------
      (magit-rev-parse "--verify" "--abbrev-ref" refname))

    (define (magit-ref-fullname refname)
      "Return fully qualified refname for REFNAME.
If REFNAME is ambiguous, return nil."
      ;; GNU Emacs's `magit-ref-fullname' (`magit-git.el:1697').
      ;;--------------------------------------------------------------
      (magit-rev-parse "--verify" "--symbolic-full-name" refname))

    (define (magit-ref-ambiguous-p refname)
      ;; GNU Emacs's `magit-ref-ambiguous-p' (`magit-git.el:1702').
      ;;--------------------------------------------------------------
      (save-match-data
        (if (string-match "\\`\\([^^~]+\\)\\(.*\\)" refname)
            (not (magit-ref-fullname (match-string-no-properties 1 refname)))
            (error "~s has an unrecognized format" refname))))

    (define (magit-ref-maybe-qualify refname . args)
      "If REFNAME is ambiguous, try to disambiguate it by prepend PREFIX to it.
Return an unambiguous refname, either REFNAME or that prefixed
with PREFIX, nil otherwise.  If REFNAME has an offset suffix
such as \"~1\", then that is preserved.  If optional PREFIX is
nil, then use \"heads/\"."
      ;; GNU Emacs's `magit-ref-maybe-qualify' (`magit-git.el:1708').
      ;;--------------------------------------------------------------
      (let ((prefix (if (pair? args) (car args) #f)))
        (if (magit-ref-ambiguous-p refname)
            (let ((refname (concat (or prefix "heads/") refname)))
              (and (not (magit-ref-ambiguous-p refname)) refname))
            refname)))

    (define (magit-ref-exists-p ref)
      ;; GNU Emacs's `magit-ref-exists-p' (`magit-git.el:1719').
      ;;--------------------------------------------------------------
      (magit-git-success "show-ref" "--verify" ref))

    (define (magit-ref-equal a b)
      "Return t if the refnames A and B are `equal'.
A symbolic-ref pointing to some ref, is `equal' to that ref,
as are two symbolic-refs pointing to the same ref.  Refnames
may be abbreviated."
      ;; GNU Emacs's `magit-ref-equal' (`magit-git.el:1722').
      ;;--------------------------------------------------------------
      (and-let ((a (magit-ref-fullname a))
                (b (magit-ref-fullname b)))
        (equal? a b)))

    (define (magit-ref-eq a b)
      "Return t if the refnames A and B are `eq'.
A symbolic-ref is `eq' to itself, but not to the ref it points
to, or to some other symbolic-ref that points to the same ref."
      ;; GNU Emacs's `magit-ref-eq' (`magit-git.el:1731').
      ;;--------------------------------------------------------------
      (let ((symbolic-a (magit-symbolic-ref-p a))
            (symbolic-b (magit-symbolic-ref-p b)))
        (or (and symbolic-a
                 symbolic-b
                 (equal? a b))
            (and (not symbolic-a)
                 (not symbolic-b)
                 (magit-ref-equal a b)))))

    (define (magit-headish)
      "Return the `HEAD' or if that doesn't exist the hash of the empty tree."
      ;; GNU Emacs's `magit-headish' (`magit-git.el:1744').
      ;;--------------------------------------------------------------
      (if (magit-no-commit-p)
          (magit-git-string "mktree")
          "HEAD"))


    (define *magit-current-blame-chunk-function* (make-parameter #f))
    ;; ^ The seam for `magit-current-blame-chunk' (`magit-blame.el'),
    ;; which `magit-commit-at-point' and
    ;; `magit-branch-or-commit-at-point' call when the buffer's
    ;; `magit-blame-mode' is on. Magit declares it with
    ;; `declare-function'; the port keeps that laziness as a parameter,
    ;; installed by magit-blame.scm when it lands.

    (define (magit-current-blame-chunk)
      ;; `magit-current-blame-chunk' (`magit-blame.el'): "Return the
      ;; blame chunk at point." Resolved through its seam.
      ;;--------------------------------------------------------------
      (let ((f (*magit-current-blame-chunk-function*)))
        (if f
            (f)
            (error "magit-current-blame-chunk: load `(schemacs external magit magit-all)' first"))))

    (define (magit-branch-at-point)
      ;; GNU Emacs's `magit-branch-at-point' (`magit-git.el:1750').
      ;;
      ;; The `pullreq' arm is guarded by `fboundp' of forge's functions;
      ;; forge is not ported, and in an Emacs without it the `and' is
      ;; nil - the constant #f says the same without calling an unbound
      ;; name.
      ;;--------------------------------------------------------------
      (magit-section-case
        (branch (oref it value))
        (commit (or (magit--painted-branch-at-point)
                    (magit-name-branch (oref it value))))
        (pullreq #f)
        (related-refs (magit--painted-branch-at-point))
        ((unpulled unpushed)
         (magit-ref-abbrev
          (replace-regexp-in-string "\\.\\.\\.?" "" (oref it value))))))

    (define (magit--painted-branch-at-point . args)
      ;; GNU Emacs's `magit--painted-branch-at-point'
      ;; (`magit-git.el:1763'). The faces it compares against are
      ;; `magit.el''s; they are symbols here, so an unported face is
      ;; simply never painted and the test is nil - which is Emacs's
      ;; answer until that face exists too.
      ;;--------------------------------------------------------------
      (let ((type (if (pair? args) (car args) #f)))
        (or (and (not (eq? type 'remote))
                 (memq (get-text-property (magit-point) 'font-lock-face)
                       (list 'magit-branch-local 'magit-branch-current))
                 (let (($ (magit-thing-at-point 'git-revision #t)))
                   (and $ (cdr-safe (magit-split-branch-name $)))))
            (and (not (eq? type 'local))
                 (memq (get-text-property (magit-point) 'font-lock-face)
                       (list 'magit-branch-remote 'magit-branch-remote-head))
                 (thing-at-point 'git-revision #t)))))

    (define (magit-local-branch-at-point)
      ;; GNU Emacs's `magit-local-branch-at-point' (`magit-git.el:1778').
      ;;--------------------------------------------------------------
      (magit-section-case
        (branch (let ((branch (magit-ref-maybe-qualify (oref it value))))
                  (if (member branch (magit-list-local-branch-names))
                      branch
                      #f)))
        (commit (or (magit--painted-branch-at-point 'local)
                    (magit-name-local-branch (oref it value))))))

    (define (magit-remote-branch-at-point)
      ;; GNU Emacs's `magit-remote-branch-at-point' (`magit-git.el:1788').
      ;;--------------------------------------------------------------
      (magit-section-case
        (branch (let ((branch (oref it value)))
                  (if (member branch (magit-list-remote-branch-names))
                      branch
                      #f)))
        (commit (or (magit--painted-branch-at-point 'remote)
                    (magit-name-remote-branch (oref it value))))))

    (define (magit-commit-at-point)
      ;; GNU Emacs's `magit-commit-at-point' (`magit-git.el:1798').
      ;;
      ;; `magit-blame-mode' and `magit-current-blame-chunk' are
      ;; `magit-blame.el''s; the mode is a buffer-local slot here and
      ;; the function arrives through a seam that is empty until that
      ;; library is ported - the C's `fboundp' test is that emptiness.
      ;; `magit-buffer-revision' is `magit-mode.el''s buffer-local.
      ;;--------------------------------------------------------------
      (or (magit-section-value-if 'commit)
          (magit-thing-at-point 'git-revision #t)
          (let ((chunk (and (buffer-local-value (current-buffer)
                                                'magit-blame-mode)
                            (magit-current-blame-chunk))))
            (and chunk (oref chunk orig-rev)))
          (and (derived-mode-p 'magit-stash-mode
                               'magit-merge-preview-mode
                               'magit-revision-mode)
               (buffer-local-value (current-buffer) 'magit-buffer-revision))))

    (define (magit-branch-or-commit-at-point)
      ;; GNU Emacs's `magit-branch-or-commit-at-point'
      ;; (`magit-git.el:1812'). The `pullreq' forge arms are #f for the
      ;; reason `magit-branch-at-point''s is; the last `and' reads two
      ;; `magit-mode.el' buffer-locals, spelled as explicit reads.
      ;;--------------------------------------------------------------
      (or (magit-section-case
            (branch (magit-ref-maybe-qualify (oref it value)))
            (commit (or (magit--painted-branch-at-point)
                        (let ((rev (oref it value)))
                          (or (magit-name-branch rev) rev))))
            (tag (magit-ref-maybe-qualify (oref it value) "tags/"))
            (pullreq #f)
            ((unpulled unpushed)
             (magit-ref-abbrev
              (replace-regexp-in-string "\\.\\.\\.?" "" (oref it value)))))
          (magit-thing-at-point 'git-revision #t)
          (let ((chunk (and (buffer-local-value (current-buffer)
                                                'magit-blame-mode)
                            (magit-current-blame-chunk))))
            (and chunk (oref chunk orig-rev)))
          (and (buffer-local-value (current-buffer) 'magit-buffer-file-name)
               (buffer-local-value (current-buffer) 'magit-buffer-revision))
          (and (derived-mode-p 'magit-stash-mode
                               'magit-merge-preview-mode
                               'magit-revision-mode)
               (buffer-local-value (current-buffer) 'magit-buffer-revision))))

    (define (magit-tag-at-point)
      ;; GNU Emacs's `magit-tag-at-point' (`magit-git.el:1831').
      ;;--------------------------------------------------------------
      (magit-section-case
        (tag (oref it value))
        (commit (magit-name-tag (oref it value)))))

    (define (magit-stash-at-point)
      ;; GNU Emacs's `magit-stash-at-point' (`magit-git.el:1837').
      ;;--------------------------------------------------------------
      (magit-section-value-if 'stash))

    (define (magit-remote-at-point)
      ;; GNU Emacs's `magit-remote-at-point' (`magit-git.el:1841').
      ;;--------------------------------------------------------------
      (magit-section-case
        (remote (oref it value))
        ((branch remote) (magit-section-parent-value it))))

    (define (magit-module-at-point . args)
      ;; GNU Emacs's `magit-module-at-point' (`magit-git.el:1846').
      ;; The C's `when' is in value position; its nil is the `if''s
      ;; else here.
      ;;--------------------------------------------------------------
      (let ((predicate (if (pair? args) (car args) #f)))
        (if (magit-section-match 'module)
            (let ((module (oref (magit-current-section) value)))
              (and (or (not predicate)
                       (predicate module))
                   module))
            #f)))

    (define (magit-repository-at-point)
      ;; GNU Emacs's `magit-repository-at-point' (`magit-git.el:1854').
      ;; `magit-repolist-mode' is `magit-repos.el''s; the symbol
      ;; comparison works whether or not that library is loaded.
      ;;--------------------------------------------------------------
      (or (magit-module-at-point)
          (and (derived-mode-p 'magit-repolist-mode)
               (tabulated-list-get-id (current-buffer)))))

    (define (magit-get-current-branch)
      "Return the refname of the currently checked out branch.
Return nil if no branch is currently checked out."
      ;; GNU Emacs's `magit-get-current-branch' (`magit-git.el:1861').
      ;;--------------------------------------------------------------
      (magit-git-string "symbolic-ref" "--short" "HEAD"))

    (define magit-get-previous-branch-timeout 0.5)
    ;; ^ GNU Emacs's `magit-get-previous-branch-timeout'
    ;; (`magit-git.el:1867'): "Maximum time to spend in
    ;; `magit-get-previous-branch'. Given as a number of seconds." A
    ;; plain `defvar` - read, never `let`-bound.

    (define (magit-get-previous-branch)
      "Return the refname of the previously checked out branch.
Return nil if no branch can be found in the `HEAD' reflog,
which is different from the current branch and still exists.
The amount of time spent searching is limited by
`magit-get-previous-branch-timeout'."
      ;; GNU Emacs's `magit-get-previous-branch' (`magit-git.el:1873').
      ;; The C's `(while (cond ...))' is a named loop whose condition
      ;; is the cond; the first clause's `(setq prev nil)' is its nil.
      ;;--------------------------------------------------------------
      (let ((t0 (float-time))
            (current (magit-get-current-branch))
            (i 1)
            (prev #f))
        (let loop ()
          (let ((continue?
                 (if (> (- (float-time) t0)
                        magit-get-previous-branch-timeout)
                     (begin
                       (set! prev #f)
                       #f)
                     (begin
                       (set! prev (magit-rev-verify (format "@{-%d}" i)))
                       (if prev
                           (begin
                             (set! prev (magit-rev-branch prev))
                             (or (not prev) (equal? prev current)))
                           #f)))))
            (when continue?
              (set! i (+ i 1))
              (loop))))
        prev))

    (define (magit--set-default-branch newname oldname)
      ;; GNU Emacs's `magit--set-default-branch' (`magit-git.el:1890').
      ;;--------------------------------------------------------------
      (let ((remote (or (magit-primary-remote)
                        (user-error "Cannot determine primary remote")))
            (branches (mapcar (llama split-string % "\t")
                              (magit-git-lines
                               "for-each-ref" "refs/heads"
                               "--format=%(refname:short)\t%(upstream:short)"))))
        (let ((old (assoc oldname branches)))
          (when (and old (not (assoc newname branches)))
            (magit-call-git "branch" "-m" oldname newname)
            (set-car! old newname)))
        (let ((new (if (magit-branch-p newname)
                       newname
                       (concat remote "/" newname))))
          (pcase-dolist (`(,branch ,upstream) branches)
            (cond ((equal? upstream oldname)
                   (magit-set-upstream-branch branch new))
                  ((equal? upstream (concat remote "/" oldname))
                   (magit-set-upstream-branch branch
                                              (concat remote "/" newname))))))))

    (define-custom magit-branch-prefer-remote-upstream #f
      "Whether to prefer the remote branch over its local counterpart.

When t, this option makes Magit fetch and checkout the remote
branch instead of the local branch.  It is used when reading a
branch name in a buffer, and when creating a local branch from a
remote one.  It only takes effect when the branch name matches
one of the strings/regexps in this option.  If a string starts
with \"^\" it is interpreted as regexp, otherwise it is
interpreted as a literal string."
      ;; GNU Emacs's `magit-branch-prefer-remote-upstream'
      ;; (`magit-branch.el:60'). A placement departure: magit-git.scm
      ;; reads it in `magit-get-indirect-upstream-branch' and sits
      ;; below magit-branch, which imports it from here.
      :package-version '(magit . "2.4.0")
      :group 'magit-branches
      :type '(repeat (choice regexp string)))

    (define (magit--get-default-branch . rest)
      ;; GNU Emacs's `magit--get-default-branch' (`magit-git.el:1904').
      ;;--------------------------------------------------------------
      (let ((update (and (pair? rest) (car rest))))
        (let ((remote (magit-primary-remote)))
          (when update
            (if (not remote)
                (user-error "Cannot determine primary remote")
                (begin
                  (message "Determining default branch...")
                  (magit-git "fetch" "--prune")
                  (magit-git "remote" "set-head" "--auto" remote)
                  (message "Determining default branch...done"))))
          (let ((branch (magit-git-string
                         "symbolic-ref" "--short"
                         (format "refs/remotes/%s/HEAD" remote))))
            (when (and update (not branch))
              (error "Cannot determine new default branch"))
            (list remote (and branch
                              (cdr (magit-split-branch-name branch))))))))

    (define (magit-set-upstream-branch branch upstream)
      "Set UPSTREAM as the upstream of BRANCH.
If UPSTREAM is nil, then unset BRANCH's upstream.
Otherwise UPSTREAM has to be an existing branch."
      ;; GNU Emacs's `magit-set-upstream-branch' (`magit-git.el:1922').
      ;;--------------------------------------------------------------
      (if upstream
          (magit-call-git "branch" "--set-upstream-to" upstream branch)
          (magit-call-git "branch" "--unset-upstream" branch)))

    (define (magit-get-upstream-ref . rest)
      "Return the upstream branch of BRANCH as a fully qualified ref.
It BRANCH is nil, then return the upstream of the current branch,
if any, nil otherwise.  If the upstream is not configured, the
configured remote is an url, or the named branch does not exist,
then return nil.  I.e.,  return an existing local or
remote-tracking branch ref."
      ;; GNU Emacs's `magit-get-upstream-ref' (`magit-git.el:1931').
      ;;--------------------------------------------------------------
      (let ((branch (and (pair? rest) (car rest))))
        (and$ (or branch (magit-get-current-branch))
              (magit-ref-fullname (concat $ "@{upstream}")))))

    (define (magit-get-upstream-branch . rest)
      "Return the name of the upstream branch of BRANCH.
It BRANCH is nil, then return the upstream of the current branch
if any, nil otherwise.  If the upstream is not configured, the
configured remote is an url, or the named branch does not exist,
then return nil.  I.e., return the name of an existing local or
remote-tracking branch.  The returned string is colorized
according to the branch type."
      ;; GNU Emacs's `magit-get-upstream-branch' (`magit-git.el:1940').
      ;;--------------------------------------------------------------
      (let ((branch (and (pair? rest) (car rest))))
        (magit--with-refresh-cache
         (list (default-directory) 'magit-get-upstream-branch branch)
         (and-let* ((branch (or branch (magit-get-current-branch)))
                    (upstream (magit-ref-abbrev
                               (concat branch "@{upstream}"))))
           (magit--propertize-face
            upstream (if (equal? (magit-get "branch" branch "remote") ".")
                         'magit-branch-local
                         'magit-branch-remote))))))

    (define (magit-get-local-upstream-branch . rest)
      ;; GNU Emacs's `magit-get-local-upstream-branch'
      ;; (`magit-git.el:1959').
      ;;--------------------------------------------------------------
      (let ((branch (and (pair? rest) (car rest))))
        (and-let* ((upstream (magit-get-upstream-branch branch))
                   (upstream (cdr (magit-split-branch-name upstream))))
          (and (magit-branch-p upstream) upstream))))

    (define (magit-get-indirect-upstream-branch branch . rest)
      ;; GNU Emacs's `magit-get-indirect-upstream-branch'
      ;; (`magit-git.el:1965').
      ;;--------------------------------------------------------------
      (let ((force (and (pair? rest) (car rest)))
            (remote (magit-get "branch" branch "remote")))
        (and remote (not (equal? remote "."))
             ;; The user has opted in...
             (or force
                 (seq-some (llama if (magit-git-success
                                      "check-ref-format" "--branch" %)
                                  (equal? % branch)
                                  (string-match-p % branch))
                           (magit-branch-prefer-remote-upstream)))
             ;; and local BRANCH tracks a remote branch...
             (let ((upstream (magit-get-upstream-branch branch)))
               ;; whose upstream...
               (and upstream
                    ;; has the same name as BRANCH...
                    (equal? (substring upstream
                                       (+ 1 (string-length remote)))
                            branch)
                    ;; and can be fast-forwarded to BRANCH.
                    (magit-rev-ancestor-p upstream branch)
                    upstream)))))

    (define (magit-get-upstream-remote . rest)
      ;; GNU Emacs's `magit-get-upstream-remote' (`magit-git.el:1993').
      ;;--------------------------------------------------------------
      (let ((branch (and (pair? rest) (car rest)))
            (allow-unnamed (and (pair? rest) (pair? (cdr rest))
                                (cadr rest))))
        (and-let* ((branch (or branch (magit-get-current-branch)))
                   (remote (magit-get "branch" branch "remote")))
          (and (not (equal? remote "."))
               (cond ((member remote (magit-list-remotes))
                      (magit--propertize-face remote 'magit-branch-remote))
                     ((and allow-unnamed
                           (string-match-p
                            "\\(\\`.\\{0,2\\}/\\|[:@]\\)" remote))
                      (magit--propertize-face remote 'bold)))))))

    (define (magit-get-unnamed-upstream . rest)
      ;; GNU Emacs's `magit-get-unnamed-upstream'
      ;; (`magit-git.el:2004').
      ;;--------------------------------------------------------------
      (let ((branch (and (pair? rest) (car rest))))
        (and-let* ((branch (or branch (magit-get-current-branch)))
                   (remote (magit-get "branch" branch "remote"))
                   (merge (magit-get "branch" branch "merge")))
          (and (magit--unnamed-upstream-p remote merge)
               (list (magit--propertize-face remote 'bold)
                     (magit--propertize-face merge
                                             'magit-branch-remote))))))

    (define (magit--unnamed-upstream-p remote merge)
      ;; GNU Emacs's `magit--unnamed-upstream-p' (`magit-git.el:2012').
      ;;--------------------------------------------------------------
      (and remote (string-match-p "\\(\\`\\.\\{0,2\\}/\\|[:@]\\)" remote)
           merge (string-prefix-p "refs/" merge)))

    (define (magit--valid-upstream-p remote merge)
      ;; GNU Emacs's `magit--valid-upstream-p' (`magit-git.el:2016').
      ;;--------------------------------------------------------------
      (and (or (equal? remote ".")
               (member remote (magit-list-remotes)))
           (string-prefix-p "refs/" merge)))

    (define (magit-get-current-remote . rest)
      ;; GNU Emacs's `magit-get-current-remote' (`magit-git.el:2021').
      ;;--------------------------------------------------------------
      (let ((allow-unnamed (and (pair? rest) (car rest))))
        (or (magit-get-upstream-remote #f allow-unnamed)
            (and-let* ((remotes (magit-list-remotes))
                       (remote (if (length= remotes 1)
                                   (car remotes)
                                   (magit-primary-remote))))
              (magit--propertize-face remote 'magit-branch-remote)))))

    (define (magit-get-push-remote . rest)
      ;; GNU Emacs's `magit-get-push-remote' (`magit-git.el:2030').
      ;; The C's `(setq branch ...)' in value position reads its new
      ;; value; `set!' here answers the unspecified value, so the
      ;; branch is read back.
      ;;--------------------------------------------------------------
      (let ((branch (and (pair? rest) (car rest))))
        (and-let ((remote
                   (or (and (or branch
                                (begin
                                  (set! branch (magit-get-current-branch))
                                  branch))
                            (magit-get "branch" branch "pushRemote"))
                       (magit-get "remote.pushDefault"))))
          (magit--propertize-face remote 'magit-branch-remote))))

    (define (magit-get-push-branch . rest)
      ;; GNU Emacs's `magit-get-push-branch' (`magit-git.el:2039').
      ;;--------------------------------------------------------------
      (let ((branch (and (pair? rest) (car rest)))
            (verify (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (magit--with-refresh-cache
         (list (default-directory) 'magit-get-push-branch branch verify)
         (and-let*
             ((branch (cond ((not branch)
                             (magit-get-current-branch))
                            ((string-prefix-p "refs/" branch)
                             (magit-ref-abbrev branch))
                            (branch)))
              (remote (magit-get-push-remote branch))
              (target (concat remote "/" branch)))
           (and (or (not verify)
                    (magit-rev-verify target))
                (magit--propertize-face target 'magit-branch-remote))))))

    (define (magit-get-@{push}-branch . rest)
      ;; GNU Emacs's `magit-get-@{push}-branch' (`magit-git.el:2056').
      ;;--------------------------------------------------------------
      (let ((branch (and (pair? rest) (car rest))))
        (and-let* ((branch (magit-ref-abbrev
                            (or branch (magit-get-current-branch))))
                   (target (magit-ref-fullname
                            (concat branch "@{push}"))))
          (magit-ref-abbrev target))))

    (define (magit-get-remote . rest)
      ;; GNU Emacs's `magit-get-remote' (`magit-git.el:2062').
      ;;--------------------------------------------------------------
      (let ((branch (and (pair? rest) (car rest))))
        (and (or branch
                 (begin (set! branch (magit-get-current-branch)) branch))
             (let ((remote (magit-get "branch" branch "remote")))
               (and (not (equal? remote "."))
                    remote)))))

    (define (magit-get-some-remote . rest)
      ;; GNU Emacs's `magit-get-some-remote' (`magit-git.el:2069').
      ;;--------------------------------------------------------------
      (let ((branch (and (pair? rest) (car rest))))
        (or (magit-get-remote branch)
            (and$ (magit-main-branch)
                  (magit-get-remote $))
            (magit-primary-remote)
            (car (magit-list-remotes)))))

    (define magit-primary-remote-names
      (list "upstream" "origin"))
    (set! magit-primary-remote-names magit-primary-remote-names)
    ;; ^ GNU Emacs's `magit-primary-remote-names' (`magit-git.el:2077'):
    ;; a plain `defvar` a user may `setq`, so the self-assignment keeps
    ;; a compiled read from folding it (the 2026-11-15 rule).

    (define (magit-primary-remote)
      "Return the primary remote.

The primary remote is the remote that tracks the repository that
other repositories are forked from.  It often is called \"origin\"
but because many people name their own fork \"origin\", using that
term would be ambiguous.  Likewise we avoid the term \"upstream\"
because a branch's @{upstream} branch may be a local branch or a
branch from a remote other than the primary remote.

If a remote exists whose name matches `magit.primaryRemote', then
that is considered the primary remote.  If no remote by that name
exists, then remotes in `magit-primary-remote-names' are tried in
order and the first remote from that list that actually exists in
the current repository is considered its primary remote."
      ;; GNU Emacs's `magit-primary-remote' (`magit-git.el:2081').
      ;;--------------------------------------------------------------
      (let ((remotes (magit-list-remotes)))
        (seq-find (llama member % remotes)
                  (delete-dups
                   (delq #f
                         (cons (magit-get "magit.primaryRemote")
                               magit-primary-remote-names))))))

    (define (magit-branch-merged-p branch . rest)
      "Return non-nil if BRANCH is merged into its upstream and TARGET.

TARGET defaults to the current branch.  If `HEAD' is detached and
TARGET is nil, then always return nil.  As a special case, if
TARGET is t, then return non-nil if BRANCH is merged into any one
of the other local branches.

If, and only if, BRANCH has an upstream, then only return non-nil
if BRANCH is merged into both TARGET (as described above) as well
as into its upstream."
      ;; GNU Emacs's `magit-branch-merged-p' (`magit-git.el:2106').
      ;; The C's `(eq target t)' is `#t' here - `t' is unbound in
      ;; Scheme.
      ;;--------------------------------------------------------------
      (let ((target (and (pair? rest) (car rest))))
        (and (if-let ((upstream (and (magit-branch-p branch)
                                     (magit-get-upstream-branch branch))))
               (magit-rev-ancestor-p branch upstream)
               #t)
             (cond-let
               ((eq? target #t)
                (delete (magit-name-local-branch branch)
                        (magit-list-containing-branches branch)))
               (#(target (or target (magit-get-current-branch)))
                (magit-rev-ancestor-p branch target))))))

    (define (magit-get-tracked refname)
      "Return the remote branch tracked by the remote-tracking branch REFNAME.
The returned value has the form (REMOTE . REF), where REMOTE is
the name of a remote and REF is the ref local to the remote."
      ;; GNU Emacs's `magit-get-tracked' (`magit-git.el:2100'). The
      ;; C's `match-str' is the file's shorthands for
      ;; `match-string-no-properties'.
      ;;--------------------------------------------------------------
      (and-let ((ref (magit-ref-fullname refname)))
        (save-match-data
          (seq-some (lambda (line)
                      (and (string-match
                            "\\`remote\\.\\([^.]+\\)\\.fetch=\\+?\\([^:]+\\):\\(.+\\)"
                            line)
                           (let ((rmt (match-string-no-properties 1 line))
                                 (src (match-string-no-properties 2 line))
                                 (dst (match-string-no-properties 3 line)))
                             (and (string-match
                                   (format "\\`%s\\'"
                                           (string-replace "*" "\\(.+\\)"
                                                           dst))
                                   ref)
                                  (cons rmt (string-replace
                                             "*"
                                             (match-string-no-properties 1 ref)
                                             src))))))
                    (magit-git-lines "config" "--local" "--list")))))

    (define (magit-split-branch-name branch)
      ;; GNU Emacs's `magit-split-branch-name' (`magit-git.el:2122').
      ;; The error's template is `~a', not `%s': this tree's reporter
      ;; formats only `~' templates.
      ;;--------------------------------------------------------------
      (cond ((member branch (magit-list-local-branch-names))
             (cons "." branch))
            ((string-match "/" branch)
             (or (seq-some (lambda (remote)
                             (and (string-match
                                   (format "\\`\\(%s\\)/\\(.+\\)\\'" remote)
                                   branch)
                                  (cons (match-string-no-properties 1 branch)
                                        (match-string-no-properties 2 branch))))
                           (magit-list-remotes))
                 (error "Invalid branch name ~a" branch)))))

    (define (magit-get-current-tag . rest)
      "Return the closest tag reachable from REV.

If optional REV is nil, then default to `HEAD'.
If optional WITH-DISTANCE is non-nil then return (TAG COMMITS),
if it is `dirty' return (TAG COMMIT DIRTY).  COMMITS is the number
of commits in `HEAD' but not in TAG and DIRTY is t if there are
uncommitted changes, nil otherwise."
      ;; GNU Emacs's `magit-get-current-tag' (`magit-git.el:2132').
      ;;--------------------------------------------------------------
      (let ((rev (and (pair? rest) (car rest)))
            (with-distance (and (pair? rest) (pair? (cdr rest))
                                (cadr rest))))
        (and-let ((str (magit-git-str
                        "describe" "--long" "--tags"
                        (and (eq? with-distance 'dirty) "--dirty")
                        rev)))
          (save-match-data
            (string-match
             "\\(.+\\)-\\(?:0[0-9]*\\|\\([0-9]+\\)\\)-g[0-9a-z]+\\(-dirty\\)?$"
             str)
            (if with-distance
                (append (list (match-string-no-properties 1 str)
                              (string-to-number
                               (or (match-string-no-properties 2 str) "0")))
                        (if (match-string-no-properties 3 str)
                            (list #t)
                            '()))
                (match-string-no-properties 1 str))))))

    (define (magit-get-next-tag . rest)
      "Return the closest tag from which REV is reachable.

If optional REV is nil, then default to `HEAD'.
If no such tag can be found or if the distance is 0 (in which
case it is the current tag, not the next), return nil instead.
If optional WITH-DISTANCE is non-nil, then return (TAG COMMITS)
where COMMITS is the number of commits in TAG but not in REV."
      ;; GNU Emacs's `magit-get-next-tag' (`magit-git.el:2154'). The
      ;; C's `when' and `unless' are values here, so each is an `if'
      ;; with an explicit #f - the unspecified value is true.
      ;;--------------------------------------------------------------
      (let ((rev (and (pair? rest) (car rest)))
            (with-distance (and (pair? rest) (pair? (cdr rest))
                                (cadr rest))))
        (and-let ((str (magit-git-str "describe" "--contains"
                                      (or rev "HEAD"))))
          (save-match-data
            (if (string-match "^[^^~]+" str)
                (begin
                  (set! str (match-string-no-properties 0 str))
                  (if (equal? str (magit-get-current-tag rev))
                      #f
                      (if with-distance
                          (list str (car (magit-rev-diff-count str rev)))
                          str)))
                #f)))))

    (define (magit-list-refs . rest)
      "Return list of references, excluding symbolic references.

When NAMESPACES is non-nil, list refs from these namespaces
rather than those from `magit-list-refs-namespaces'.

FORMAT is passed to the \"--format\" flag of \"git for-each-ref\"
and defaults to \"%(refname)\".

SORTBY is a key or list of keys to pass to the \"--sort\" flag
of \"git for-each-ref\" to sort the refs within each namespace.
When nil, use `magit-list-refs-sortby'.  If both are nil, use
\"version:refname\", but only for \"refs/tags\"."
      ;; GNU Emacs's `magit-list-refs' (`magit-git.el:2167'). The
      ;; separator between the symref flag and the value is a form
      ;; feed, written `\f' here as in the C.
      ;;--------------------------------------------------------------
      (let ((namespaces (and (pair? rest) (car rest)))
            (format (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (sortby (and (pair? rest) (pair? (cdr rest))
                         (pair? (cddr rest)) (caddr rest))))
        (let ((format (concat "--format=%(symref)\f"
                              (or format "%(refname)")))
              (sortby (mapcar (llama concat "--sort=" %)
                              (ensure-list
                               (or sortby (magit-list-refs-sortby))))))
          (seq-keep (lambda (line)
                      (pcase-let* ((`(,symrefp ,value)
                                    (split-string line "\f"))
                                   (symrefp (not (equal? symrefp ""))))
                        (and (not symrefp) value)))
                    (mapcan (lambda (ns)
                              (if (and (null? sortby)
                                       (equal? ns "refs/tags"))
                                  (magit-git-lines
                                   "for-each-ref" format
                                   "--sort=-version:refname" ns)
                                  (magit-git-lines
                                   "for-each-ref" format sortby ns)))
                            (ensure-list
                             (or namespaces
                                 (magit-list-refs-namespaces))))))))

    (define (magit-list-branches)
      "Return list of local and remote-tracking branches."
      ;; GNU Emacs's `magit-list-branches' (`magit-git.el:2196').
      ;;--------------------------------------------------------------
      (magit-list-refs (list "refs/heads" "refs/remotes")))

    (define (magit-list-local-branches)
      "Return list of local branches."
      ;; GNU Emacs's `magit-list-local-branches' (`magit-git.el:2201').
      ;;--------------------------------------------------------------
      (magit-list-refs "refs/heads"))

    (define (magit-list-remote-branches . rest)
      "Return list of remote-tracking branches.
If optional REMOTE is non-nil, return only branches from that remote."
      ;; GNU Emacs's `magit-list-remote-branches' (`magit-git.el:2206').
      ;;--------------------------------------------------------------
      (let ((remote (and (pair? rest) (car rest))))
        (magit-list-refs (concat "refs/remotes/" remote))))

    (define (magit-list-related-branches relation . rest)
      "Return list of branches related to REV.
RELATION must be one of \"--contains\", \"--no-contains\", \"--merged\",
\"--no-merged\" and \"--points-at\".  If optional REV is nil, default to
the \"HEAD\" commit.  Optional ARGS are additional arguments passed to
\"git branch\"."
      ;; GNU Emacs's `magit-list-related-branches' (`magit-git.el:2213').
      ;;--------------------------------------------------------------
      (let ((rev (and (pair? rest) (car rest)))
            (args (if (and (pair? rest) (pair? (cdr rest)))
                      (cdr rest)
                      '())))
        (seq-remove (llama string-match-p "\\(\\`(HEAD\\|HEAD -> \\)" %)
                    (mapcar (llama substring % 2)
                            (magit-git-lines "branch" args relation rev)))))

    (define (magit-list-containing-branches . rest)
      "Return list of branches containing REV.
If optional REV is nil, default to the \"HEAD\" commit.
Optional ARGS are additional arguments passed to \"git branch\"."
      ;; GNU Emacs's `magit-list-containing-branches'
      ;; (`magit-git.el:2225').
      ;;--------------------------------------------------------------
      (let ((rev (and (pair? rest) (car rest)))
            (args (if (and (pair? rest) (pair? (cdr rest)))
                      (cdr rest)
                      '())))
        (magit-list-related-branches "--contains" rev args)))

    (define-custom magit-published-branches (list "origin/master")
      "List of branches that are considered to be published."
      ;; GNU Emacs's `magit-published-branches' (`magit-branch.el:206').
      ;; A placement departure: magit-git.scm reads it in
      ;; `magit-list-publishing-branches', and magit-branch.scm is not
      ;; ported; that file imports it from here when it lands.
      :package-version '(magit . "2.13.0")
      :group 'magit-commands
      :type '(repeat string))

    (define (magit-list-publishing-branches . rest)
      ;; GNU Emacs's `magit-list-publishing-branches'
      ;; (`magit-git.el:2232').
      ;;--------------------------------------------------------------
      (let ((rev (and (pair? rest) (car rest))))
        (seq-filter (llama magit-rev-ancestor-p (or rev "HEAD") %)
                    (magit-published-branches))))

    (define (magit-list-merged-branches . rest)
      "Return list of branches merged into REV.
If optional REV is nil, default to the \"HEAD\" commit.
Optional ARGS are additional arguments passed to \"git branch\"."
      ;; GNU Emacs's `magit-list-merged-branches'
      ;; (`magit-git.el:2236').
      ;;--------------------------------------------------------------
      (let ((rev (and (pair? rest) (car rest)))
            (args (if (and (pair? rest) (pair? (cdr rest)))
                      (cdr rest)
                      '())))
        (magit-list-related-branches "--merged" rev args)))

    (define (magit-list-unmerged-branches . rest)
      "Return list of branches not merged into REV.
If optional REV is nil, default to the \"HEAD\" commit.
Optional ARGS are additional arguments passed to \"git branch\"."
      ;; GNU Emacs's `magit-list-unmerged-branches'
      ;; (`magit-git.el:2244').
      ;;--------------------------------------------------------------
      (let ((rev (and (pair? rest) (car rest)))
            (args (if (and (pair? rest) (pair? (cdr rest)))
                      (cdr rest)
                      '())))
        (magit-list-related-branches "--no-merged" rev args)))

    (define (magit-list-unmerged-to-upstream-branches)
      "Return list of branches not merged into their respective upstreams."
      ;; GNU Emacs's `magit-list-unmerged-to-upstream-branches'
      ;; (`magit-git.el:2252').
      ;;--------------------------------------------------------------
      (seq-filter (llama and-let ((upstream (magit-get-upstream-branch %)))
                    (member % (magit-list-unmerged-branches upstream)))
                  (magit-list-local-branch-names)))

    (define (magit-list-branches-pointing-at rev)
      "Return list of branches pointing at REV."
      ;; GNU Emacs's `magit-list-branches-pointing-at'
      ;; (`magit-git.el:2259').
      ;;--------------------------------------------------------------
      (let ((re (format "\\`%s refs/\\(heads\\|remotes\\)/\\(.*\\)\\'"
                        (magit-rev-verify rev))))
        (seq-keep (llama and (string-match re %)
                         (let ((name (match-string-no-properties 2 %)))
                           (and (not (string-suffix-p "HEAD" name))
                                name)))
                  (magit-git-lines "show-ref"))))

    (define (magit-list-refnames . rest)
      ;; GNU Emacs's `magit-list-refnames' (`magit-git.el:2269').
      ;;--------------------------------------------------------------
      (let ((namespaces (and (pair? rest) (car rest)))
            (include-special (and (pair? rest) (pair? (cdr rest))
                                  (cadr rest))))
        (nconc (magit-list-refs namespaces "%(refname:short)")
               (and include-special
                    (magit-list-special-refnames)))))

    (define magit-special-refnames
      (list "HEAD" "ORIG_HEAD" "FETCH_HEAD" "MERGE_HEAD" "CHERRY_PICK_HEAD"))
    (set! magit-special-refnames magit-special-refnames)
    ;; ^ GNU Emacs's `magit-special-refnames' (`magit-git.el:2274'): a
    ;; plain `defvar` a user may `setq`, with the self-assignment
    ;; against the compiler's constant folding.

    (define (magit-list-special-refnames)
      ;; GNU Emacs's `magit-list-special-refnames'
      ;; (`magit-git.el:2277').
      ;;--------------------------------------------------------------
      (let ((gitdir (magit-gitdir)))
        (cl-remove-if-not (llama file-exists-p (expand-file-name % gitdir))
                          magit-special-refnames)))

    (define (magit-list-branch-names)
      ;; GNU Emacs's `magit-list-branch-names' (`magit-git.el:2283').
      ;;--------------------------------------------------------------
      (magit-list-refnames (list "refs/heads" "refs/remotes")))

    (define (magit-list-local-branch-names)
      ;; GNU Emacs's `magit-list-local-branch-names'
      ;; (`magit-git.el:2286').
      ;;--------------------------------------------------------------
      (magit-list-refnames "refs/heads"))

    (define (magit-list-remote-branch-names . rest)
      ;; GNU Emacs's `magit-list-remote-branch-names'
      ;; (`magit-git.el:2289').
      ;;--------------------------------------------------------------
      (let ((remote (and (pair? rest) (car rest)))
            (relative (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (if (and remote relative)
            (let ((regexp (format "^refs/remotes/%s/\\(.+\\)" remote)))
              (seq-keep (llama and (string-match regexp %)
                               (match-string-no-properties 1 %))
                        (magit-list-remote-branches remote)))
            (magit-list-refnames (concat "refs/remotes/" remote)))))

    (define (magit-format-refs format . args)
      ;; GNU Emacs's `magit-format-refs' (`magit-git.el:2298').
      ;;--------------------------------------------------------------
      (let ((lines (magit-git-lines
                    "for-each-ref" (concat "--format=" format)
                    (or args (list "refs/heads" "refs/remotes"
                                   "refs/tags")))))
        (if (string-search "\f" format)
            (mapcar (llama split-string % "\f") lines)
            lines)))

    (define (magit-list-remotes)
      ;; GNU Emacs's `magit-list-remotes' (`magit-git.el:2308').
      ;;--------------------------------------------------------------
      (magit-git-lines "remote"))

    (define (magit-list-tags)
      ;; GNU Emacs's `magit-list-tags' (`magit-git.el:2312').
      ;;--------------------------------------------------------------
      (magit-git-lines "tag"))

    (define (magit-list-stashes . rest)
      ;; GNU Emacs's `magit-list-stashes' (`magit-git.el:2316').
      ;;--------------------------------------------------------------
      (let ((format (and (pair? rest) (car rest))))
        (magit-git-lines "stash" "list"
                         (concat "--format=" (or format "%gd")))))

    (define (magit-list-active-notes-refs)
      "Return notes refs according to `core.notesRef' and `notes.displayRef'."
      ;; GNU Emacs's `magit-list-active-notes-refs'
      ;; (`magit-git.el:2320').
      ;;--------------------------------------------------------------
      (magit-git-lines "for-each-ref" "--format=%(refname)"
                       (or (magit-get "core.notesRef") "refs/notes/commits")
                       (magit-get-all "notes.displayRef")))

    (define (magit-list-notes-refnames)
      ;; GNU Emacs's `magit-list-notes-refnames' (`magit-git.el:2327').
      ;;--------------------------------------------------------------
      (mapcar (llama substring % 6) (magit-list-refnames "refs/notes")))

    (define (magit-remote-list-tags remote)
      ;; GNU Emacs's `magit-remote-list-tags' (`magit-git.el:2330').
      ;;--------------------------------------------------------------
      (seq-keep (llama and (not (string-suffix-p "^{}" %))
                       (substring % 51))
                (magit-git-lines "ls-remote" "--tags" remote)))

    (define (magit-remote-list-branches remote)
      ;; GNU Emacs's `magit-remote-list-branches' (`magit-git.el:2336').
      ;;--------------------------------------------------------------
      (seq-keep (llama and (not (string-suffix-p "^{}" %))
                       (substring % 52))
                (magit-git-lines "ls-remote" "--heads" remote)))

    (define (magit-remote-list-refs remote)
      ;; GNU Emacs's `magit-remote-list-refs' (`magit-git.el:2342').
      ;;--------------------------------------------------------------
      (seq-keep (llama and (not (string-suffix-p "^{}" %))
                       (substring % 41))
                (magit-git-lines "ls-remote" remote)))

    (define (magit-remote-head remote)
      ;; GNU Emacs's `magit-remote-head' (`magit-git.el:2348'). The
      ;; C's `\s' escapes in the regexp are spaces (measured: Emacs's
      ;; string reader turns `\s' into a space), written out here.
      ;;--------------------------------------------------------------
      (and$ (cl-find-if (llama string-match
                               "\\`ref: refs/heads/\\([^ \t]+\\)[ \t]HEAD\\'" %)
                        (magit-git-lines "ls-remote" "--symref"
                                         remote "HEAD"))
            (match-string-no-properties 1 $)))


    (define (magit-list-modified-modules)
      ;; GNU Emacs's `magit-list-modified-modules'
      ;; (`magit-git.el:2332'). `match-str' is the file's shorthands for
      ;; `match-string-no-properties'.
      ;;--------------------------------------------------------------
      (seq-keep (llama and (string-match "\\`\\+\\([^ ]+\\) \\(.+\\) (.+)\\'" %)
                       (match-string-no-properties 2 %))
                (magit-git-lines "submodule" "status")))

    (define (magit-list-module-paths)
      ;; GNU Emacs's `magit-list-module-paths' (`magit-git.el:2337').
      ;;--------------------------------------------------------------
      (magit-with-toplevel
        (seq-keep (llama and
                         (string-match "^160000 [0-9a-z]\\{40,\\} 0\t\\(.+\\)$" %)
                         (match-string-no-properties 1 %))
                  (magit-git-items "ls-files" "-z" "--stage"))))

    (define (magit-list-module-names)
      ;; GNU Emacs's `magit-list-module-names' (`magit-git.el:2343').
      ;;--------------------------------------------------------------
      (mapcar magit-get-submodule-name (magit-list-module-paths)))

    (define (magit-get-submodule-name path)
      "Return the name of the submodule at PATH.
PATH has to be relative to the super-repository."
      ;; GNU Emacs's `magit-get-submodule-name' (`magit-git.el:2346').
      ;; The C's `(substring ... 10 -5)' is `%substring' (Guile's
      ;; `substring' has no negative indices); the error's template is
      ;; `~a', which this tree's reporter formats.
      ;;--------------------------------------------------------------
      (if (magit-git-version>= "2.38.0")
          ;; "git submodule--helper name" was removed,
          ;; but might still come back in another form.
          (%substring
           (car (split-string
                 (car (or (magit-git-items
                           "config" "-z"
                           "-f" (expand-file-name ".gitmodules" (magit-toplevel))
                           "--get-regexp" "^submodule\\..*\\.path$"
                           (concat "^" (regexp-quote
                                        (directory-file-name path)) "$"))
                          (error "No such submodule `~a'" path)))
                 "\n"))
           10 -5)
          (magit-git-string "submodule--helper" "name" path)))

    (define (%magit-set-nth! list index value)
      ;; Emacs's `(setf (nth INDEX LIST) VALUE)' - a host compensation:
      ;; the tree has no `setf' places over lists, and the C mutates the
      ;; worktree list it is building. Answers VALUE, as `setf' does.
      ;;--------------------------------------------------------------
      (let loop ((cell list) (k index))
        (cond ((null? cell) (error "Args out of range: ~a" index))
              ((= k 0) (set-car! cell value) value)
              (else (loop (cdr cell) (- k 1))))))

    (define (magit-list-worktrees)
      "Return list of the worktrees of this repository.

The returned list has the form (PATH COMMIT BRANCH BARE DETACHED
LOCKED PRUNABLE).  The last four elements are booleans, with the
exception of LOCKED and PRUNABLE, which may also be strings.
See git-worktree(1) manpage for the meaning of the various parts.

This function corrects a situation where \"git worktree list\"
would claim a worktree is bare, even though the working tree is
specified using `core.worktree'."
      ;; GNU Emacs's `magit-list-worktrees' (`magit-git.el:2364'). The
      ;; C's `(setf (nth N worktree) ...)' is `%magit-set-nth!'; the
      ;; `let*' binding `default-directory' is
      ;; `call-with-buffer-local', the tree's spelling of Emacs's `let'
      ;; of a buffer-local.
      ;;--------------------------------------------------------------
      (let ((remote (file-remote-p (default-directory)))
            (worktrees '())
            (worktree #f))
        (dolist (line (if (magit-git-version>= "2.36")
                          (magit-git-items "worktree" "list" "--porcelain" "-z")
                          (magit-git-lines "worktree" "list" "--porcelain")))
          (cond ((string-prefix-p "worktree" line)
                 (let ((path (substring line 9)))
                   (when remote
                     (set! path (concat remote path)))
                   ;; If the git directory is separate from the main
                   ;; worktree, then "git worktree" returns the git
                   ;; directory instead of the worktree, which isn't
                   ;; what it is supposed to do and not what we want.
                   ;; However, if the worktree has been removed, then
                   ;; we want to return it anyway; instead of nil.
                   (set! path (or (magit-toplevel path) path))
                   (set! worktree (list path #f #f #f #f #f #f))
                   (set! worktrees (cons worktree worktrees))))
                ((string-prefix-p "HEAD" line)
                 (%magit-set-nth! worktree 1 (substring line 5)))
                ((string-prefix-p "branch" line)
                 (%magit-set-nth! worktree 2 (substring line 18)))
                ((string-equal line "bare")
                 (let* ((default-directory (car worktree))
                        (wt (call-with-buffer-local
                             'default-directory default-directory
                             (lambda ()
                               (and (not (magit-get-boolean "core.bare"))
                                    (magit-get "core.worktree"))))))
                   (cond ((and wt (file-exists-p (expand-file-name wt)))
                          (%magit-set-nth! worktree 0 (expand-file-name wt))
                          (%magit-set-nth! worktree 2 (magit-rev-parse "HEAD"))
                          (%magit-set-nth! worktree 3
                                           (magit-get-current-branch)))
                         (else (%magit-set-nth! worktree 3 #t)))))
                ((string-equal line "detached")
                 (%magit-set-nth! worktree 4 #t))
                ((string-prefix-p "locked" line)
                 (%magit-set-nth! worktree 5
                                  (if (> (string-length line) 6)
                                      (substring line 7)
                                      #t)))
                ((string-prefix-p "prunable" line)
                 (%magit-set-nth! worktree 6
                                  (if (> (string-length line) 8)
                                      (substring line 9)
                                      #t)))))
        (nreverse worktrees)))

    (define (magit-symbolic-ref-p string)
      "Return t if STRING is a reference, nil otherwise.
Signal an error if STRING is not a string."
      ;; GNU Emacs's `magit-symbolic-ref-p' (`magit-git.el:2416').
      ;;--------------------------------------------------------------
      (cl-assert (stringp string))
      (magit-git-success "symbolic-ref" "--quiet" string))

    (define (magit-ref-p string)
      "Return t if STRING is a reference, nil otherwise.
Signal an error if STRING is not a string."
      ;; GNU Emacs's `magit-ref-p' (`magit-git.el:2422').
      ;;--------------------------------------------------------------
      (cl-assert (stringp string))
      (and (magit-ref-fullname string)
           (not (magit-symbolic-ref-p string))))

    (define (magit-branch-p string)
      "Return t if STRING is a local or remote-tracking branch, nil otherwise.
Signal an error if STRING is not a string."
      ;; GNU Emacs's `magit-branch-p' (`magit-git.el:2429').
      ;;--------------------------------------------------------------
      (cl-assert (stringp string))
      (or (magit-local-branch-p string)
          (magit-remote-branch-p string)))

    (define (magit-local-branch-p string)
      "Return t if STRING is a local branch.
Signal an error if STRING is not a string."
      ;; GNU Emacs's `magit-local-branch-p' (`magit-git.el:2436').
      ;;--------------------------------------------------------------
      (cl-assert (stringp string))
      (magit-git-success "show-ref" "--quiet"
                         (if (magit-git-version>= "2.46")
                             "--branches"
                             "--heads")
                         string))

    (define (magit-remote-branch-p string)
      "Return t if STRING is a remote-tracking branch, nil otherwise.
Signal an error if STRING is not a string."
      ;; GNU Emacs's `magit-remote-branch-p' (`magit-git.el:2444').
      ;;--------------------------------------------------------------
      (cl-assert (stringp string))
      (seq-some (lambda (line)
                  (let ((ref (cadr (split-string line " "))))
                    (or (equal? string ref)
                        (equal? string (substring ref 5))
                        (equal? string (substring ref 13)))))
                (magit-git-lines "show-ref" string)))

    (define (magit-tag-p string)
      "Return t if STRING is an annotated or lightweight tag, nil otherwise.
Signal an error if STRING is not a string."
      ;; GNU Emacs's `magit-tag-p' (`magit-git.el:2456').
      ;;--------------------------------------------------------------
      (cl-assert (stringp string))
      (magit-git-success "show-ref" "--quiet" "--tags" string))

    (define (magit-annotated-tag-p string)
      "Return t if STRING is an annotated tag, nil otherwise.
Signal an error if STRING is not a string."
      ;; GNU Emacs's `magit-annotated-tag-p' (`magit-git.el:2463').
      ;;--------------------------------------------------------------
      (cl-assert (stringp string))
      (equal? (magit-object-type string) "tag"))

    (define (magit-lightweight-tag-p string)
      "Return t if STRING is a lightweight (un-annotated) tag, nil otherwise.
Signal an error if STRING is not a string."
      ;; GNU Emacs's `magit-lightweight-tag-p' (`magit-git.el:2470').
      ;;--------------------------------------------------------------
      (cl-assert (stringp string))
      (and (magit-tag-p string)
           (not (magit-annotated-tag-p string))))

    (define (magit-remote-p string)
      "Return t if STRING is a remote, nil otherwise.
Signal an error if STRING is not a string."
      ;; GNU Emacs's `magit-remote-p' (`magit-git.el:2477').
      ;;--------------------------------------------------------------
      (cl-assert (stringp string))
      (and (member string (magit-list-remotes)) #t))

    (define (magit-branch-set-face branch)
      ;; GNU Emacs's `magit-branch-set-face' (`magit-git.el:2483').
      ;;--------------------------------------------------------------
      (magit--propertize-face branch (if (magit-local-branch-p branch)
                                         'magit-branch-local
                                         'magit-branch-remote)))

    (define magit-main-branch-names
      (list "main" "master" "trunk" "development"))
    (set! magit-main-branch-names magit-main-branch-names)
    ;; ^ GNU Emacs's `magit-main-branch-names' (`magit-git.el:2488'):
    ;; "Branch names intended to be used for the primary branch. Use
    ;; function `magit-main-branch' to get the name actually used in the
    ;; current repository." A plain `defvar` a user may `setq`; the
    ;; self-assignment is against the compiler's constant folding.

    (define magit-long-lived-branches
      (append magit-main-branch-names (list "maint" "next")))
    (set! magit-long-lived-branches magit-long-lived-branches)
    ;; ^ GNU Emacs's `magit-long-lived-branches' (`magit-git.el:2495'):
    ;; "Branch names intended to be used for long lived branches."

    (define (magit-main-branch . rest)
      "Return the main branch.

If a branch exists whose name matches `init.defaultBranch', then
that is considered the main branch.  If no branch by that name
exists, then the branch names in `magit-main-branch-names' are
tried in order.  The first branch from that list that actually
exists in the current repository is considered its main branch.

If optional REMOTE is non-nil, return its default branch.  If the
symbolic ref \"refs/remotes/<REMOTE>/HEAD\" exists, return the branch
it refers to, else use the same heuristic as when determining the
local default."
      ;; GNU Emacs's `magit-main-branch' (`magit-git.el:2500').
      ;;--------------------------------------------------------------
      (let ((remote (and (pair? rest) (car rest))))
        (or (and remote
                 (magit-git-string "symbolic-ref" "--short"
                                   (format "refs/remotes/%s/HEAD" remote)))
            (let* ((branches (if remote
                                 (magit-list-remote-branch-names remote #t)
                                 (magit-list-local-branch-names)))
                   (branch (seq-find (llama member % branches)
                                     (delete-dups
                                      (delq #f
                                            (cons (magit-get "init.defaultBranch")
                                                  magit-main-branch-names))))))
              (if (and remote branch)
                  (concat remote "/" branch)
                  branch)))))

    (define (magit-rev-diff-count a b . rest)
      "Return the commits in A but not B and vice versa.
Return a list of two integers: (A>B B>A).

If `first-parent' is set, traverse only first parents."
      ;; GNU Emacs's `magit-rev-diff-count' (`magit-git.el:2521').
      ;;--------------------------------------------------------------
      (let ((first-parent (and (pair? rest) (car rest))))
        (mapcar string-to-number
                (split-string
                 (magit-git-string "rev-list"
                                   "--count" "--left-right"
                                   (and first-parent "--first-parent")
                                   (concat a "..." b))
                 "\t"))))


    ;;----------------------------------------------------------------
    ;; magit-process.el pieces this file needs
    ;;------------------------------------------------------------------
    ;;
    ;; A placement departure: `magit-patch-id' below calls
    ;; `magit-process-file', and magit-process.scm is above this
    ;; library, so the function and the little it needs are carried
    ;; here and magit-process.scm imports them.

    (define-custom magit-process-ensure-unix-line-ending #t
      "Whether Magit should ensure a unix coding system when talking to Git."
      ;; GNU Emacs's `magit-process-ensure-unix-line-ending'
      ;; (`magit-process.el:242').
      :package-version '(magit . "2.6.0")
      :group 'magit-process
      :type 'boolean)

    (define *magit-process-record-invocations* #f)
    (set! *magit-process-record-invocations* *magit-process-record-invocations*)
    ;; ^ GNU Emacs's `magit-process-record-invocations'
    ;; (`magit-process.el:427'): a plain `defvar` whose toggle command
    ;; `setq`s it; the self-assignment is against the compiler's
    ;; constant folding.

    (define *magit-process-record-buffer-name*
      " *magit-process-file record*")
    (set! *magit-process-record-buffer-name*
          *magit-process-record-buffer-name*)
    ;; ^ GNU Emacs's `magit-process-record-buffer-name'
    ;; (`magit-process.el:428').

    (define *magit-process-record-entry-format* "%T %%d $ %%a")
    (set! *magit-process-record-entry-format*
          *magit-process-record-entry-format*)
    ;; ^ GNU Emacs's `magit-process-record-entry-format'
    ;; (`magit-process.el:429').

    (define-command (magit-toggle-subprocess-record)
      "Toggle whether subprocess invocations are recorded.

When enabled, all subprocesses started by `magit-process-file' are
logged into the buffer specified by `magit-process-record-buffer-name'
using the format `magit-process-record-entry-format'.  This is for
debugging purposes.

This is in addition to and distinct from the default logging done by
default, and additional logging enabled with ~magit-toggle-git-debug~.

For alternatives, see info node `(magit)Debugging Tools'."
      ;; GNU Emacs's `magit-toggle-subprocess-record'
      ;; (`magit-process.el:432'). `set!` answers the unspecified value,
      ;; so the new value is taken first.
      ;;--------------------------------------------------------------
      (interactive '())
      (let ((now (not *magit-process-record-invocations*)))
        (set! *magit-process-record-invocations* now)
        (message "Recording of subprocess invocations %s"
                 (if now "enabled" "disabled"))))

    (define (magit-process--format-arguments program args)
      ;; GNU Emacs's `magit-process--format-arguments'
      ;; (`magit-process.el:852').
      ;;--------------------------------------------------------------
      (cond
       ((and args (equal? program (magit-git-executable)))
        (pcase-let ((`(,global ,local)
                     (magit-process-git-arguments--split program args)))
          (concat
           (propertize (file-name-nondirectory program)
                       'font-lock-face 'magit-section-heading)
           " "
           (propertize (magit--ellipsis)
                       'font-lock-face 'magit-section-heading
                       'help-echo (string-join global " "))
           " "
           (propertize (mapconcat shell-quote-argument local " ")
                       'font-lock-face 'magit-section-heading))))
       ((and args (equal? program shell-file-name))
        (propertize (cadr args)
                    'font-lock-face 'magit-section-heading))
       (else
        (concat (propertize (file-name-nondirectory program)
                            'font-lock-face 'magit-section-heading)
                " "
                (propertize (mapconcat shell-quote-argument args " ")
                            'font-lock-face 'magit-section-heading)))))

    (define (magit--process-coding-system)
      ;; GNU Emacs's `magit--process-coding-system'
      ;; (`magit-process.el:1111').
      ;;--------------------------------------------------------------
      (let ((fro (or (magit-git-output-coding-system)
                     (car (*default-process-coding-system*))))
            (to (cdr (*default-process-coding-system*))))
        (if (magit-process-ensure-unix-line-ending)
            (cons (coding-system-change-eol-conversion fro 'unix)
                  (coding-system-change-eol-conversion to 'unix))
            (cons fro to))))

    (define (magit-process-file process . rest)
      "Process files synchronously in a separate process.
Return the exit code.  Similar to `process-file' but temporarily
enable Cygwin's \"noglob\" option during the call and ensure unix
eol conversion."
      ;; GNU Emacs's `magit-process-file' (`magit-process.el:534').
      ;; The Cygwin arm is dead here (`system-type' is `gnu/linux'), as
      ;; the C's own `when` tests. `messages-buffer-name' and
      ;; `inhibit-message' are parameters in this tree, so the C's
      ;; `let' is `parameterize`.
      ;;--------------------------------------------------------------
      (let ((infile (and (pair? rest) (car rest)))
            (buffer (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (display (and (pair? rest) (pair? (cdr rest))
                          (pair? (cddr rest)) (caddr rest)))
            (args (if (and (pair? rest) (pair? (cdr rest))
                           (pair? (cddr rest)) (pair? (cdddr rest)))
                      (cdddr rest)
                      '())))
        (when *magit-process-record-invocations*
          (parameterize ((*messages-buffer-name*
                          *magit-process-record-buffer-name*)
                         (*inhibit-message* #t))
            (message
             "%s" (format-spec
                   (format-time-string *magit-process-record-entry-format*)
                   (list (cons #\d (abbreviate-file-name
                                    (default-directory)))
                         (cons #\a (magit-process--format-arguments
                                    process args)))))))
        (parameterize ((*process-environment* (magit-process-environment))
                       (*default-process-coding-system*
                        (magit--process-coding-system)))
          (apply process-file process infile buffer display args))))

    ;;----------------------------------------------------------------
    ;; The abbreviations - `magit-git.el:2533'
    ;;------------------------------------------------------------------

    (define (magit-abbrev-length)
      ;; GNU Emacs's `magit-abbrev-length' (`magit-git.el:2533').
      ;;--------------------------------------------------------------
      (cond-let*
        (#(abbrev (magit-get "core.abbrev"))
         #(_ (not (equal? abbrev "auto")))
         (string-to-number abbrev))
        ;; Guess the length git will be using based on an example
        ;; abbreviation.  Actually HEAD's abbreviation might be an
        ;; outlier, so use the shorter of the abbreviations for two
        ;; commits.  See #3034.
        (#(head (magit-rev-parse "--short" "HEAD"))
         #(head-len (%length head))
         (min head-len
              (if-let ((rev (magit-rev-parse "--short" "HEAD~")))
                (%length rev)
                head-len)))
        ;; We're on an unborn branch, but perhaps the repository has
        ;; other commits.  See #4123.
        (#(commits (magit-git-lines "rev-list" "-n2" "--all" "--abbrev-commit"))
         (apply min (mapcar %length commits)))
        ;; A commit does not exist.  Fall back to the default of 7.
        (7)))

    (define (magit-abbrev-arg . rest)
      ;; GNU Emacs's `magit-abbrev-arg' (`magit-git.el:2556').
      ;;--------------------------------------------------------------
      (let ((arg (and (pair? rest) (car rest))))
        (format "--%s=%d" (or arg "abbrev") (magit-abbrev-length))))

    (define (magit-rev-abbrev rev)
      ;; GNU Emacs's `magit-rev-abbrev' (`magit-git.el:2559').
      ;;--------------------------------------------------------------
      (magit-rev-parse (magit-abbrev-arg "short") rev))

    (define (magit--abbrev-if-oid obj)
      ;; GNU Emacs's `magit--abbrev-if-oid' (`magit-git.el:2562').
      ;;--------------------------------------------------------------
      (cond ((member obj (list "{index}" "{worktree}")) obj)
            ((magit-ref-p obj) obj)
            ((magit-rev-parse (magit-abbrev-arg "short") obj))
            (else obj)))

    (define (magit-commit-children rev . rest)
      ;; GNU Emacs's `magit-commit-children' (`magit-git.el:2568').
      ;;--------------------------------------------------------------
      (let ((args (and (pair? rest) (car rest))))
        (seq-keep (lambda (line)
                    (pcase-let ((`(,child . ,parents)
                                 (split-string line " ")))
                      (and (member rev parents) child)))
                  (magit-git-lines "log" "--format=%H %P"
                                   (or args (list "--branches" "--tags"
                                                  "--remotes"))
                                   "--not" rev))))

    (define (magit-commit-parents rev)
      ;; GNU Emacs's `magit-commit-parents' (`magit-git.el:2575').
      ;;--------------------------------------------------------------
      (and$ (magit-git-string "rev-list" "-1" "--parents" rev)
            (cdr (split-string $))))

    (define (magit-patch-id rev)
      ;; GNU Emacs's `magit-patch-id' (`magit-git.el:2580'). The
      ;; connection-local-variables wrapper is files-x.scm's, a
      ;; body-only macro here (no remote connections exist).
      ;;--------------------------------------------------------------
      (with-connection-local-variables
        (magit--with-temp-process-buffer
          (magit-process-file
           shell-file-name #f (list #t #f) #f shell-command-switch
           (let ((exec (shell-quote-argument (magit-git-executable))))
             (format "%s diff-tree -u %s | %s patch-id" exec rev exec)))
          ;; The C's `(car (split-string ...))' answers nil for an
          ;; empty buffer (a root commit has no diff); `car-safe' is
          ;; Elisp's `car' on nil.
          (car-safe (split-string (buffer-string))))))

    (define (magit-rev-format format . rest)
      ;; GNU Emacs's `magit-rev-format' (`magit-git.el:2588').
      ;; Prefer "git log --no-walk" to "git show --no-patch" because it
      ;; performs better in some scenarios.
      ;;--------------------------------------------------------------
      (let ((rev (and (pair? rest) (car rest)))
            (args (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (let ((str (magit-git-string "log" "--no-walk"
                                     (concat "--format=" format) args
                                     (if rev (magit--rev-dereference rev) "HEAD")
                                     "--")))
          (and (not (string-equal str ""))
               str))))

    (define (magit-rev-insert-format format . rest)
      ;; GNU Emacs's `magit-rev-insert-format' (`magit-git.el:2597').
      ;; Prefer "git log --no-walk" to "git show --no-patch" because it
      ;; performs better in some scenarios.
      ;;--------------------------------------------------------------
      (let ((rev (and (pair? rest) (car rest)))
            (args (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (magit-git-insert "log" "--no-walk"
                          (concat "--format=" format) args
                          (if rev (magit--rev-dereference rev) "HEAD")
                          "--")))

    (define (magit-format-rev-summary rev)
      ;; GNU Emacs's `magit-format-rev-summary' (`magit-git.el:2603').
      ;;--------------------------------------------------------------
      (and-let ((str (magit-rev-format "%h %s" rev)))
        (begin
          (magit--put-face 0 (string-match " " str) 'magit-hash str)
          str)))

    (define magit-ref-namespaces
      (list (cons "\\`HEAD\\'" 'magit-head)
            (cons "\\`refs/tags/\\(.+\\)" 'magit-tag)
            (cons "\\`refs/heads/\\(.+\\)" 'magit-branch-local)
            (cons "\\`refs/remotes/\\(.+\\)" 'magit-branch-remote)
            (cons "\\`refs/bisect/\\(bad\\)" 'magit-bisect-bad)
            (cons "\\`refs/bisect/\\(skip.*\\)" 'magit-bisect-skip)
            (cons "\\`refs/bisect/\\(good.*\\)" 'magit-bisect-good)
            (cons "\\`refs/stash$" 'magit-refname-stash)
            (cons "\\`refs/wip/\\(.+\\)" 'magit-refname-wip)
            (cons "\\`refs/pullreqs/\\(.+\\)" 'magit-refname-pullreq)
            (cons "\\`\\(bad\\):" 'magit-bisect-bad)
            (cons "\\`\\(skip\\):" 'magit-bisect-skip)
            (cons "\\`\\(good\\):" 'magit-bisect-good)
            (cons "\\`\\(.+\\)" 'magit-refname)))
    (set! magit-ref-namespaces magit-ref-namespaces)
    ;; ^ GNU Emacs's `magit-ref-namespaces' (`magit-git.el:2612'): "How
    ;; refs are formatted for display. ... Each entry controls how a
    ;; certain type of ref is displayed, and has the form (REGEXP .
    ;; FACE). ..." A plain `defvar` a user may `setq`, with the
    ;; self-assignment against the compiler's constant folding.

    (define (magit-format-ref-labels string)
      ;; GNU Emacs's `magit-format-ref-labels' (`magit-git.el:2630').
      ;; The C's `push` in value position (the last `cond` clause) is a
      ;; `set!` of a cons; the local named `push` is a name only.
      ;;--------------------------------------------------------------
      (save-match-data
        (let ((refs (split-string
                     (replace-regexp-in-string "\\(tag: \\|HEAD -> \\)" ""
                                               string)
                     ", " #t))
              (state #f) (head #f) (upstream #f)
              (tags '()) (branches '()) (remotes '()) (other '())
              (combined '()))
          (dolist (ref refs)
            (let* ((face (cdr (seq-find (llama string-match (car %) ref)
                                        magit-ref-namespaces)))
                   (name (match-string-no-properties 1 ref))
                   (name (if (and name
                                  (not (string-prefix-p "refs/tags/" ref))
                                  (magit-rev-verify (concat "refs/tags/" name)))
                             (magit-ref-abbrev ref)
                             (or name ref)))
                   (name (magit--propertize-face name face)))
              (cl-case face
                ((magit-bisect-bad magit-bisect-skip magit-bisect-good)
                 (set! state name))
                (magit-head
                 (set! head (magit--propertize-face "@" 'magit-head)))
                (magit-tag (set! tags (cons name tags)))
                (magit-branch-local (set! branches (cons name branches)))
                (magit-branch-remote (set! remotes (cons name remotes)))
                (t (set! other (cons name other))))))
          (set! remotes
                (seq-keep
                 (lambda (name)
                   (if (string-match "\\`\\([^/]*\\)/\\(.*\\)\\'" name)
                       (let ((r (match-string-no-properties 1 name))
                             (b (match-string-no-properties 2 name)))
                         (and (not (equal? b "HEAD"))
                              (if (equal? (concat "refs/remotes/" name)
                                          (magit-git-string
                                           "symbolic-ref"
                                           (format "refs/remotes/%s/HEAD" r)))
                                  (magit--propertize-face
                                   name 'magit-branch-remote-head)
                                  name)))
                       name))
                 remotes))
          (let* ((current (magit-get-current-branch))
                 (target (magit-get-upstream-branch current)))
            (dolist (name branches)
              (let ((push (car-safe (member (magit-get-push-branch name)
                                            remotes))))
                (when push
                  (set! remotes (delete push remotes))
                  (string-match "^[^/]*/" push)
                  (set! push (substring push 0 (match-end 0))))
                (cond
                 ((equal? name current)
                  (set! head
                        (concat push
                                (magit--propertize-face
                                 name 'magit-branch-current))))
                 ((equal? name target)
                  (set! upstream
                        (concat push
                                (magit--propertize-face
                                 name '(magit-branch-upstream
                                        magit-branch-local)))))
                 (else (set! combined (cons (concat push name) combined))))))
            (cond-let
              ((or upstream (not target)))
              ((member target remotes)
               (magit--add-face-text-property
                0 (%length target) 'magit-branch-upstream #f target)
               (set! upstream target)
               (set! remotes (delete target remotes)))
              (#(target (car-safe (member target combined)))
               (magit--add-face-text-property
                0 (%length target) 'magit-branch-upstream #f target)
               (set! upstream target)
               (set! combined (delete target combined)))))
          (string-join (flatten-tree
                        (append (list state head upstream)
                                (nreverse tags)
                                (nreverse combined)
                                (nreverse remotes)
                                other))
                       " "))))

    (define (magit-object-type object)
      ;; GNU Emacs's `magit-object-type' (`magit-git.el:2722').
      ;;--------------------------------------------------------------
      (magit-git-string "cat-file" "-t" object))


    ;;----------------------------------------------------------------
    ;; The two macros - `magit-git.el:2726', `:2740'
    ;;------------------------------------------------------------------

    (define-syntax magit-with-blob
      (lambda (stx)
        (syntax-case stx ()
          ((_ rev file body ...)
           (let ((saved (datum->syntax stx (gensym "saved-file"))))
             #`(magit--with-temp-process-buffer
                 ;; Emacs's `(let ((buffer-file-name FILE)) ...)'. The
                 ;; variable is a stored field here, not a symbol-keyed
                 ;; buffer-local, so `call-with-buffer-local' - which
                 ;; binds the slot table - would not be seen by
                 ;; `buffer-file-name''s reader; the dynamic binding is
                 ;; a save and restore of the field.
                 (let ((#,saved (buffer-file-name)))
                   (dynamic-wind
                     (lambda () #f)
                     (lambda ()
                       (set!buffer-file-name (current-buffer) file)
                       (save-excursion
                         (magit-git-insert "cat-file" "-p"
                                           (concat rev ":"
                                                   (buffer-file-name))))
                       ;; **The C's `decode-coding-inserted-region` is not
                       ;; carried.** It re-decodes the inserted text as the
                       ;; file's coding system; here `magit-git-insert` has
                       ;; already inserted characters (the process layer
                       ;; decoded them) and `decode-coding-region`, which is
                       ;; what mule.el's function is built on, does not exist
                       ;; - a buffer is code points and there is no unibyte
                       ;; text to convert. What the C does beyond the
                       ;; conversion - the undo bookkeeping and
                       ;; `last-coding-system-used` - goes with it.
                       body ...)
                     (lambda ()
                       (set!buffer-file-name (current-buffer) #,saved))))))))))

    (define-syntax magit-with-temp-index
      (lambda (stx)
        (syntax-case stx ()
          ((_ tree arg body ...)
           (let ((file (datum->syntax stx (gensym "file")))
                 (tree-var (datum->syntax stx (gensym "tree"))))
             #`(parameterize ((*magit--refresh-cache* #f))
                 (let ((#,file (magit-convert-filename-for-git
                                (make-temp-name
                                 (expand-file-name "index.magit."
                                                   (magit-gitdir))))))
                   (dynamic-wind
                     (lambda () #f)
                     (lambda ()
                       (magit-with-toplevel
                         ;; Emacs's `when-let*' over `((tree tree) (_
                         ;; (not ...)))', written out as a `let' and an
                         ;; `if'. `cond-let' reads its input through
                         ;; `syntax->datum' and re-emits every caller
                         ;; piece with the context of the whole form;
                         ;; here the form is this macro's own template,
                         ;; so a caller-bound identifier (ARG, or the
                         ;; caller's TREE) would come out resolved in
                         ;; magit-git instead of at the call site - a
                         ;; "possibly unbound variable" warning and an
                         ;; unbound variable at run time. A direct `let'
                         ;; and `if' keep each pattern variable's own
                         ;; syntax.
                         (let ((#,tree-var tree))
                           (if (and #,tree-var
                                    (not (magit-git-success
                                          "read-tree" arg #,tree-var
                                          (concat "--index-output="
                                                  #,file))))
                               (error "Cannot read tree ~a" #,tree-var)
                               #f))
                         (with-environment-variables
                             (("GIT_INDEX_FILE" #,file))
                           body ...)))
                     (lambda ()
                       (ignore-errors
                         (delete-file
                          (concat (file-remote-p (default-directory))
                                  #,file))))))))))))

    ;;----------------------------------------------------------------
    ;; Building trees - `magit-git.el:2756'
    ;;------------------------------------------------------------------

    (define (magit-commit-tree message . rest)
      ;; GNU Emacs's `magit-commit-tree' (`magit-git.el:2756'). The
      ;; mapcan's `(##list "-p" %)` is the lambda over `%`.
      ;;--------------------------------------------------------------
      (let ((tree (and (pair? rest) (car rest)))
            (parents (if (and (pair? rest) (pair? (cdr rest)))
                         (cdr rest)
                         '())))
        (magit-git-string "commit-tree" "--no-gpg-sign" "-m" message
                          (mapcan (llama list "-p" %) (delq #f parents))
                          (or tree
                              (magit-git-string "write-tree")
                              (error "Cannot write tree")))))

    (define (magit-commit-worktree message . rest)
      ;; GNU Emacs's `magit-commit-worktree' (`magit-git.el:2763').
      ;;--------------------------------------------------------------
      (let ((arg (and (pair? rest) (car rest)))
            (other-parents (if (and (pair? rest) (pair? (cdr rest)))
                               (cdr rest)
                               '())))
        (magit-with-temp-index "HEAD" arg
          (and (magit-update-files (magit-unstaged-files))
               (apply magit-commit-tree message #f "HEAD" other-parents)))))

    (define (magit-update-files files)
      ;; GNU Emacs's `magit-update-files' (`magit-git.el:2770').
      ;;--------------------------------------------------------------
      (magit-git-success "update-index" "--add" "--remove" "--" files))

    (define (magit-update-ref ref message rev)
      ;; GNU Emacs's `magit-update-ref' (`magit-git.el:2774').
      ;;--------------------------------------------------------------
      (parameterize ((*magit--refresh-cache* #f))
        (if (zero? (magit-call-git "update-ref" "--create-reflog"
                                   "-m" message ref rev
                                   (or (magit-rev-verify ref) "")))
            #f
            (error "Cannot update ~a with ~a" ref rev))))

    ;;----------------------------------------------------------------
    ;; Ranges - `magit-git.el:2782'
    ;;------------------------------------------------------------------

    (define magit-range-re
      (concat "\\`\\([^ \t]*[^.]\\)?"       ; revA
              "\\(\\.\\.\\.?\\)"            ; range marker
              "\\([^.][^ \t]*\\)?\\'"))     ; revB
    (set! magit-range-re magit-range-re)
    ;; ^ GNU Emacs's `magit-range-re' (`magit-git.el:2782'): a
    ;; `defconst` a user may still read; the self-assignment is against
    ;; the compiler's constant folding.

    (define (magit-split-range range . rest)
      ;; GNU Emacs's `magit-split-range' (`magit-git.el:2788`).
      ;;--------------------------------------------------------------
      (let ((abbrev (and (pair? rest) (car rest))))
        (pcase-let* ((`(,beg ,end ,sep) (magit--split-range-raw range))
                     (beg (or beg "HEAD"))
                     (end (or end "HEAD")))
          (when abbrev
            (set! beg (magit--abbrev-if-oid beg))
            (set! end (magit--abbrev-if-oid end)))
          (pcase sep
            (".." (cons beg end))
            ("..." (and$ (magit-merge-base beg end)
                         (cons (if abbrev (magit-rev-abbrev $) $)
                               end)))))))

    (define (magit--split-range-raw range)
      ;; GNU Emacs's `magit--split-range-raw' (`magit-git.el:2800').
      ;;--------------------------------------------------------------
      (and (string-match magit-range-re range)
           (magit-bind-match-strings (beg sep end) range
             (and (or beg end)
                  (list beg end sep)))))

    (define (magit-hash-range range)
      "Return a string with the revisions in RANGE replaced with commit oids.
Either side of RANGE may be omitted, and RANGE may be just a revision.
If either revision cannot be dereferenced as a commit, signal an error."
      ;; GNU Emacs's `magit-hash-range' (`magit-git.el:2808').
      ;;--------------------------------------------------------------
      (if (string-match magit-range-re range)
          (magit-bind-match-strings (beg sep end) range
            (and (or beg end)
                 (let ((beg-oid (and beg (magit-commit-oid beg)))
                       (end-oid (and end (magit-commit-oid end))))
                   (and (or (not beg) beg-oid)
                        (or (not end) end-oid)
                        (concat beg-oid sep end-oid)))))
          (magit-commit-oid range)))

    (define magit-revision-faces
      (list 'magit-hash
            'magit-tag
            'magit-branch-remote
            'magit-branch-remote-head
            'magit-branch-local
            'magit-branch-current
            'magit-branch-upstream
            'magit-branch-warning
            'magit-head
            'magit-refname
            'magit-refname-stash
            'magit-refname-wip
            'magit-refname-pullreq))
    (set! magit-revision-faces magit-revision-faces)
    ;; ^ GNU Emacs's `magit-revision-faces' (`magit-git.el:2821'): the
    ;; faces a revision in arbitrary text must carry to be taken for a
    ;; reference.

    ;;----------------------------------------------------------------
    ;; The thingatpt block - `magit-git.el:2831'
    ;;------------------------------------------------------------------

    (define (magit-thingatpt--git-revision . rest)
      ;; GNU Emacs's `magit-thingatpt--git-revision'
      ;; (`magit-git.el:2832'). The `put` of the `thing-at-point`
      ;; property is at the end of this section, after both functions -
      ;; a `put` here evaluates its argument, and the C's `#'` does not.
      ;; The C's `\s` in the character-class string is a space
      ;; (measured), written out.
      ;;--------------------------------------------------------------
      (let ((disallow (and (pair? rest) (car rest))))
        (and-let* ((bounds
                    (let ((c (concat " \n\t~^:?*[\\" disallow)))
                      (cl-letf
                          (((get 'git-revision 'beginning-op)
                            (lambda ()
                              (if (re-search-backward (format "[%s]" c) #f #t)
                                  (forward-char)
                                  (goto-char (point-min)))))
                           ((get 'git-revision 'end-op)
                            (lambda ()
                              (re-search-forward (format "\\=[^%s]*" c)
                                                 #f #t))))
                        (bounds-of-thing-at-point 'git-revision))))
                   (string (buffer-substring-no-properties (car bounds)
                                                           (cdr bounds)))
                   ;; References are allowed to contain most parentheses and
                   ;; most punctuation, but if those characters appear at the
                   ;; edges of a possible reference in arbitrary text, then
                   ;; they are much more likely to be intended as just that:
                   ;; punctuation and delimiters.
                   (string (thread-first string
                             (string-trim-left "[(</]")
                             (string-trim-right "[])>/.,;!]"))))
          (let ((disallow #f))
            (when (or (string-match-p "\\.\\." string)
                      (string-match-p "/\\." string))
              (set! disallow (concat disallow ".")))
            (when (string-match-p "@{" string)
              (set! disallow (concat disallow "@{")))
            (if disallow
                ;; These additional restrictions overcompensate,
                ;; but that only matters in rare cases.
                (magit-thingatpt--git-revision disallow)
                (and (not (equal? string "@"))
                     (or (and (>= (%length string) 7)
                              (string-match-p "[a-z]" string)
                              (magit-commit-oid string #t))
                         (and (magit-ref-p string)
                              (member (get-text-property (point) 'face)
                                      magit-revision-faces)))
                     string))))))

    (define (magit-thingatpt--git-revision-range)
      ;; GNU Emacs's `magit-thingatpt--git-revision-range'
      ;; (`magit-git.el:2874'): "Support hashes but no references."
      ;;--------------------------------------------------------------
      (and-let* ((bounds
                  (cl-letf (((get 'git-revision 'beginning-op)
                             (lambda ()
                               (if (re-search-backward "[^a-z0-9.]" #f #t)
                                   (forward-char)
                                   (goto-char (point-min)))))
                            ((get 'git-revision 'end-op)
                             (lambda ()
                               (and (re-search-forward "[^a-z0-9.]" #f #t)
                                    (backward-char)))))
                    (bounds-of-thing-at-point 'git-revision)))
                 (range (buffer-substring-no-properties (car bounds)
                                                        (cdr bounds))))
        ;; Validate but return as-is.
        (and (magit-hash-range range) range)))

    (put 'git-revision 'thing-at-point magit-thingatpt--git-revision)
    (put 'git-revision-range 'thing-at-point magit-thingatpt--git-revision-range)

    ;;----------------------------------------------------------------
    ;; Completion - `magit-git.el:2892'
    ;;------------------------------------------------------------------

    (define magit-revision-history (make<history> '()))
    ;; ^ GNU Emacs's `magit-revision-history' (`magit-git.el:2894'):
    ;; "History of revisions read until now." Emacs's variable holds a
    ;; list and `completing-read' adds to it through the symbol; this
    ;; tree's histories are `<history>' records the prompt is handed
    ;; directly (minibuffer.scm), so the definition is the record and
    ;; every call site passes the value where the C passes the symbol.

    (define (magit--minibuf-default-add-commit)
      ;; GNU Emacs's `magit--minibuf-default-add-commit'
      ;; (`magit-git.el:2896'): install a minibuffer-default adder that
      ;; offers the revision at point. The C's `functionp' over FN is
      ;; `procedure?' here - a function value in this tree is a
      ;; procedure, and there are no function symbols to intern.
      ;;--------------------------------------------------------------
      (let ((fn (minibuffer-default-add-function)))
        (set!minibuffer-default-add-function
         (lambda ()
           (let ((rest (and (procedure? fn) (fn))))
             (if-let ((commit
                       (with-selected-window (minibuffer-selected-window)
                         (or (magit-thing-at-point 'git-revision-range #t)
                             (magit-commit-at-point)))))
               (let ((rest (cons commit (delete commit (or rest '()))))
                     ;; `minibuffer-default` is the prompt's record field
                     ;; here; Emacs's variable is read from the prompt.
                     (def (let ((mb (*minibuffer*)))
                            (and mb (minibuffer-default mb)))))
                 (if (list? def)
                     (append def rest)
                     (cons def (delete def rest))))
               rest))))))

    (define (magit-read-branch prompt . rest)
      ;; GNU Emacs's `magit-read-branch' (`magit-git.el:2914').
      ;;--------------------------------------------------------------
      (let ((secondary-default (and (pair? rest) (car rest))))
        (magit-completing-read prompt (magit-list-branch-names)
                               #f #t #f magit-revision-history
                               (or (magit-branch-at-point)
                                   secondary-default
                                   (magit-get-current-branch)))))

    (define (magit-read-branch-or-commit prompt . rest)
      ;; GNU Emacs's `magit-read-branch-or-commit'
      ;; (`magit-git.el:2922'). The C's `#'`-quoted setup function is
      ;; the procedure itself here (only comment lines are dropped).
      ;;--------------------------------------------------------------
      (let* ((secondary-default (and (pair? rest) (car rest)))
             (exclude (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
             (current (magit-get-current-branch))
             (branch-at-point (magit-branch-at-point))
             (commit-at-point (magit-commit-at-point))
             (exclude (ensure-list exclude))
             (choices (cl-set-difference (magit-list-refnames #f #t)
                                         exclude ':test equal?)))
        (when (member current exclude)
          (set! current #f))
        (when (member branch-at-point exclude)
          (set! branch-at-point #f))
        (when (and commit-at-point (not branch-at-point))
          (set! choices (cons commit-at-point choices)))
        (minibuffer-with-setup-hook
         magit--minibuf-default-add-commit
         (lambda ()
           (magit-completing-read
            prompt choices #f 'any #f magit-revision-history
            (or branch-at-point commit-at-point secondary-default current))))))

    (define (magit-read-range-or-commit prompt . rest)
      ;; GNU Emacs's `magit-read-range-or-commit'
      ;; (`magit-git.el:2939').
      ;;--------------------------------------------------------------
      (let ((secondary-default (and (pair? rest) (car rest))))
        (magit-read-range
         prompt
         (or (and-let ((revs (magit-region-values '(commit branch) #t)))
               (prog1 (concat (car (last revs)) ".." (car revs))
                 (deactivate-mark)))
             (magit-branch-or-commit-at-point)
             secondary-default
             (magit-get-current-branch)))))

    (define (magit-read-range prompt . rest)
      ;; GNU Emacs's `magit-read-range' (`magit-git.el:2950'). The
      ;; setup hook's `(setq-local crm-separator ...)' writes the
      ;; minibuffer buffer's `crm-separator' slot, which `crm.el`'s
      ;; reader consults (`%crm-separator`). The C's `let' of
      ;; `crm-prompt' binds the defcustom dynamically; here that is a
      ;; `parameterize' of the starred parameter.
      ;;--------------------------------------------------------------
      (let ((default (and (pair? rest) (car rest))))
        (minibuffer-with-setup-hook
         (lambda ()
           (magit--minibuf-default-add-commit)
           (set-buffer-local-value! (current-buffer)
                                    'crm-separator "\\.\\.\\.?"))
         (lambda ()
           (parameterize ((*crm-prompt* "%p"))
             (magit-completing-read-multiple
              (concat prompt ": ")
              (magit-list-refnames)
              #f 'any #f magit-revision-history default #f #t))))))

    (define (magit-read-remote-branch prompt . rest)
      ;; GNU Emacs's `magit-read-remote-branch' (`magit-git.el:2964').
      ;; The C's `(##concat % "/" local-branch)' is `llama'.
      ;;--------------------------------------------------------------
      (let ((remote (and (pair? rest) (car rest)))
            (default (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (local-branch (and (pair? rest) (pair? (cdr rest))
                               (pair? (cddr rest)) (caddr rest)))
            (require-match (and (pair? rest) (pair? (cdr rest))
                                (pair? (cddr rest)) (pair? (cdddr rest))
                                (cadddr rest))))
        (let ((choice (magit-completing-read
                       prompt
                       (cl-union
                        (and local-branch
                             (if remote
                                 (list local-branch)
                                 (mapcar (llama concat % "/" local-branch)
                                         (magit-list-remotes))))
                        (magit-list-remote-branch-names remote #t)
                        ':test equal?)
                       #f (or require-match 'any)
                       #f magit-revision-history default)))
          (if (or remote (string-match "\\`\\([^/]+\\)/\\(.+\\)" choice))
              choice
              (user-error "`~a' doesn't have the form REMOTE/BRANCH" choice)))))

    (define (magit-read-refspec prompt remote)
      ;; GNU Emacs's `magit-read-refspec' (`magit-git.el:2980').
      ;;--------------------------------------------------------------
      (magit-completing-read prompt
                             (prog2 (message "Determining available refs...")
                                 (magit-remote-list-refs remote)
                               (message "Determining available refs...done"))
                             #f 'any))

    (define (magit-read-local-branch prompt . rest)
      ;; GNU Emacs's `magit-read-local-branch' (`magit-git.el:2988').
      ;;--------------------------------------------------------------
      (let ((secondary-default (and (pair? rest) (car rest))))
        (magit-completing-read prompt (magit-list-local-branch-names)
                               #f #t #f magit-revision-history
                               (or (magit-local-branch-at-point)
                                   secondary-default
                                   (magit-get-current-branch)))))

    (define (magit-read-local-branch-or-commit prompt)
      ;; GNU Emacs's `magit-read-local-branch-or-commit'
      ;; (`magit-git.el:2996'). The C's `push' is a `set!' of a cons.
      ;;--------------------------------------------------------------
      (let ((choices (nconc (magit-list-local-branch-names)
                            (magit-list-special-refnames)))
            (commit (magit-commit-at-point)))
        (when commit
          (set! choices (cons commit choices)))
        (minibuffer-with-setup-hook
         magit--minibuf-default-add-commit
         (lambda ()
           (magit-completing-read prompt choices
                                  #f 'any #f magit-revision-history
                                  (or (magit-local-branch-at-point) commit))))))

    (define (magit-read-local-branch-or-ref prompt . rest)
      ;; GNU Emacs's `magit-read-local-branch-or-ref'
      ;; (`magit-git.el:3006').
      ;;--------------------------------------------------------------
      (let ((secondary-default (and (pair? rest) (car rest))))
        (magit-completing-read
         prompt (nconc (magit-list-local-branch-names)
                       (magit-list-refs "refs/"))
         #f #t #f magit-revision-history
         (or (magit-local-branch-at-point)
             secondary-default
             (magit-get-current-branch)))))

    (define (magit-read-other-branch prompt . rest)
      ;; GNU Emacs's `magit-read-other-branch' (`magit-git.el:3014').
      ;;--------------------------------------------------------------
      (let* ((exclude (and (pair? rest) (car rest)))
             (secondary-default (and (pair? rest) (pair? (cdr rest))
                                     (cadr rest)))
             (current (magit-get-current-branch))
             (atpoint (magit-branch-at-point))
             (exclude (or exclude current))
             (default (or (and (not (equal? atpoint exclude)) atpoint)
                          (and (not (equal? current exclude)) current)
                          secondary-default
                          (magit-get-previous-branch))))
        (magit-completing-read prompt (delete exclude (magit-list-branch-names))
                               #f #t #f magit-revision-history default)))

    (define (magit-read-other-branch-or-commit prompt . rest)
      ;; GNU Emacs's `magit-read-other-branch-or-commit'
      ;; (`magit-git.el:3028').
      ;;--------------------------------------------------------------
      (let* ((exclude-arg (and (pair? rest) (car rest)))
             (secondary-default (and (pair? rest) (pair? (cdr rest))
                                     (cadr rest)))
             (current (magit-get-current-branch))
             (atpoint (magit-branch-or-commit-at-point))
             (exclude (or exclude-arg current))
             (default (or (and (not (equal? atpoint exclude))
                               (not (and (not current)
                                         (magit-rev-equal atpoint "HEAD")))
                               atpoint)
                          (and (not (equal? current exclude)) current)
                          secondary-default
                          (magit-get-previous-branch))))
        (minibuffer-with-setup-hook
         magit--minibuf-default-add-commit
         (lambda ()
           (magit-completing-read prompt (delete exclude (magit-list-refnames))
                                  #f 'any #f magit-revision-history default)))))

    (define (magit-read-other-branches-or-commits prompt . rest)
      ;; GNU Emacs's `magit-read-other-branches-or-commits'
      ;; (`magit-git.el:3044').
      ;;--------------------------------------------------------------
      (let* ((exclude-arg (and (pair? rest) (car rest)))
             (secondary-default (and (pair? rest) (pair? (cdr rest))
                                     (cadr rest)))
             (current (magit-get-current-branch))
             (atpoint (magit-branch-or-commit-at-point))
             (exclude (or exclude-arg current))
             (default (or (and (not (equal? atpoint exclude))
                               (not (and (not current)
                                         (magit-rev-equal atpoint "HEAD")))
                               atpoint)
                          (and (not (equal? current exclude)) current)
                          secondary-default
                          (magit-get-previous-branch))))
        (minibuffer-with-setup-hook
         magit--minibuf-default-add-commit
         (lambda ()
           (magit-completing-read-multiple
            prompt (delete exclude (magit-list-refnames))
            #f 'any #f magit-revision-history default)))))

    (define (magit-read-other-local-branch prompt . rest)
      ;; GNU Emacs's `magit-read-other-local-branch'
      ;; (`magit-git.el:3060').
      ;;--------------------------------------------------------------
      (let* ((exclude-arg (and (pair? rest) (car rest)))
             (secondary-default (and (pair? rest) (pair? (cdr rest))
                                     (cadr rest)))
             (current (magit-get-current-branch))
             (atpoint (magit-local-branch-at-point))
             (exclude (or exclude-arg current))
             (default (or (and (not (equal? atpoint exclude)) atpoint)
                          (and (not (equal? current exclude)) current)
                          secondary-default
                          (magit-get-previous-branch))))
        (magit-completing-read prompt
                               (delete exclude (magit-list-local-branch-names))
                               #f #t #f magit-revision-history default)))

    (define (magit-read-branch-prefer-other prompt)
      ;; GNU Emacs's `magit-read-branch-prefer-other'
      ;; (`magit-git.el:3072'). The C's `(##not (equal % current))' is
      ;; `llama not'.
      ;;--------------------------------------------------------------
      (let* ((current (magit-get-current-branch))
             (commit (magit-commit-at-point))
             (atrev (and commit (magit-list-branches-pointing-at commit)))
             (atpoint (magit--painted-branch-at-point)))
        (magit-completing-read prompt (magit-list-branch-names)
                               #f #t #f magit-revision-history
                               (or (magit-section-value-if 'branch)
                                   atpoint
                                   (and (not (cdr-safe atrev))
                                        (car-safe atrev))
                                   (seq-find (llama not (equal? % current))
                                             atrev)
                                   (magit-get-previous-branch)
                                   (car-safe atrev)))))

    (define (magit-read-upstream-branch . rest)
      "Read the upstream for BRANCH using PROMPT.
If optional BRANCH is nil, then read the upstream for the
current branch, or raise an error if no branch is checked
out.  Only existing branches can be selected."
      ;; GNU Emacs's `magit-read-upstream-branch' (`magit-git.el:3084').
      ;;--------------------------------------------------------------
      (let ((branch (and (pair? rest) (car rest)))
            (prompt (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (unless branch
          (set! branch (or (magit-get-current-branch)
                           (error "Need a branch to set its upstream"))))
        (let ((branches (delete branch (magit-list-branch-names))))
          (magit-completing-read
           (or prompt (format "Change upstream of %s to" branch))
           branches #f #t #f magit-revision-history
           (or (let ((r (car-safe (member (magit-remote-branch-at-point)
                                          branches)))
                     (l (car-safe (member (magit-local-branch-at-point)
                                          branches))))
                 (if (magit-prefer-remote-upstream) (or r l) (or l r)))
               (and-let ((main (magit-main-branch)))
                 (let ((r (car-safe (member (concat "origin/" main) branches)))
                       (l (car-safe (member main branches))))
                   (if (magit-prefer-remote-upstream) (or r l) (or l r))))
               (car-safe (member (magit-get-previous-branch) branches)))))))

    (define (magit-read-starting-point prompt . rest)
      ;; GNU Emacs's `magit-read-starting-point' (`magit-git.el:3114').
      ;; The C's `(bound-and-true-p ivy-mode)' is the fact #f: ivy is
      ;; not ported and cannot be loaded, so the face-carrying arm is
      ;; the one taken, as in an Emacs without ivy.
      ;;--------------------------------------------------------------
      (let ((branch (and (pair? rest) (car rest)))
            (default (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (or (minibuffer-with-setup-hook
             magit--minibuf-default-add-commit
             (lambda ()
               (magit-completing-read
                (concat prompt
                        (and branch
                             (concat " " (magit--propertize-face
                                          branch 'magit-branch-local)))
                        " starting at")
                (let ((refnames (magit-list-refnames)))
                  (when-let ((upstream (magit-get-upstream-branch)))
                    (set! refnames (cons upstream
                                         (delete upstream refnames))))
                  (nconc refnames
                         (list "HEAD")
                         (directory-files (magit-gitdir) #f "_HEAD\\'")))
                #f 'any #f magit-revision-history
                (or default (magit--default-starting-point)))))
            (user-error "Nothing selected"))))

    (define (magit--default-starting-point)
      ;; GNU Emacs's `magit--default-starting-point'
      ;; (`magit-git.el:3141').
      ;;--------------------------------------------------------------
      (or (let ((r (magit-remote-branch-at-point))
                (l (magit-local-branch-at-point)))
            (if (magit-prefer-remote-upstream) (or r l) (or l r)))
          (magit-commit-at-point)
          (magit-stash-at-point)
          (magit-get-current-branch)))

    (define (magit-read-tag prompt)
      ;; GNU Emacs's `magit-read-tag' (`magit-git.el:3150').
      ;;--------------------------------------------------------------
      (magit-completing-read prompt (magit-list-tags) #f #t #f
                             magit-revision-history
                             (magit-tag-at-point)))

    (define (magit-read-stash prompt)
      ;; GNU Emacs's `magit-read-stash' (`magit-git.el:3155'). The
      ;; C's `match-str' shorthand is `match-string-no-properties'; its
      ;; STRING argument reads the match out of CHOICE.
      ;;--------------------------------------------------------------
      (let* ((atpoint (magit-stash-at-point))
             (default (and atpoint
                           (concat atpoint (magit-rev-format " %s" atpoint))))
             (choices (mapcar
                       (lambda (c)
                         (pcase-let ((`(,rev ,msg) (split-string c "\x00;")))
                           (concat (propertize rev 'face 'magit-hash)
                                   " " msg)))
                       (magit-list-stashes "%gd%x00%s")))
             (choice (magit-completing-read prompt choices
                                            #f #t #f #f default
                                            (car-safe choices))))
        (and choice
             (string-match "^\\([^ ]+\\) \\(.+\\)" choice)
             (substring-no-properties
              (match-string-no-properties 1 choice)))))

    (define (magit-read-shelved-branch prompt)
      ;; GNU Emacs's `magit-read-shelved-branch' (`magit-git.el:3173').
      ;;--------------------------------------------------------------
      (magit-completing-read
       prompt
       (mapcar (llama %substring % 8)
               (nreverse (magit-list-refnames "refs/shelved")))
       #f #t #f #f
       (and$ (magit-section-value-if 'shelved-branch)
             (%substring $ 13))))

    (define (magit-read-remote prompt . rest)
      ;; GNU Emacs's `magit-read-remote' (`magit-git.el:3181').
      ;;--------------------------------------------------------------
      (let ((default (and (pair? rest) (car rest)))
            (use-only (and (pair? rest) (pair? (cdr rest)) (cadr rest))))
        (let ((remotes (magit-list-remotes)))
          (if (and use-only (length= remotes 1))
              (car remotes)
              (magit-completing-read prompt remotes
                                     #f #t #f #f
                                     (or default
                                         (magit-remote-at-point)
                                         (magit-get-remote)))))))

    (define (magit-read-remote-or-url prompt . rest)
      ;; GNU Emacs's `magit-read-remote-or-url' (`magit-git.el:3191').
      ;;--------------------------------------------------------------
      (let ((default (and (pair? rest) (car rest))))
        (magit-completing-read prompt
                               (nconc (magit-list-remotes)
                                      (list "https://" "git://" "git@"))
                               #f 'any #f #f
                               (or default
                                   (magit-remote-at-point)
                                   (magit-get-remote)))))

    (define (magit-read-module-path prompt . rest)
      ;; GNU Emacs's `magit-read-module-path' (`magit-git.el:3200').
      ;; The C's `(let ((default-directory dir)) ...)' is
      ;; `call-with-buffer-local' - a dynamic binding of a buffer-local.
      ;;--------------------------------------------------------------
      (let ((predicate (and (pair? rest) (car rest))))
        (magit-completing-read prompt (magit-list-module-paths)
                               (and predicate
                                    (let ((dir (default-directory)))
                                      (lambda (module)
                                        (call-with-buffer-local
                                         'default-directory dir
                                         (lambda ()
                                           (predicate module))))))
                               #t #f #f
                               (magit-module-at-point predicate))))

    (define (magit-module-confirm verb . rest)
      ;; GNU Emacs's `magit-module-confirm' (`magit-git.el:3210'). The
      ;; C's `let' of `magit--refresh-cache' is a `parameterize' (the
      ;; cache is the parameter `*magit--refresh-cache*').
      ;;--------------------------------------------------------------
      (let ((predicate (and (pair? rest) (car rest))))
        (parameterize ((*magit--refresh-cache* (list (cons 0 0))))
          (let ((modules #f))
            (cond
             ((current-prefix-arg)
              (set! modules (magit-list-module-paths))
              (when predicate
                (set! modules (seq-filter predicate modules)))
              (unless modules
                (if predicate
                    (user-error "No modules satisfying ~a available" predicate)
                    (user-error "No modules available"))))
             (else
              (set! modules (magit-region-values 'module))
              (when modules
                (when predicate
                  (set! modules (seq-filter predicate modules)))
                (unless modules
                  (user-error "No modules satisfying ~a selected" predicate)))))
            (if (or (length> modules 1) (current-prefix-arg))
                (magit-confirm #t #f (format "%s %%d modules" verb) #f
                               modules)
                (list (magit-read-module-path
                       (format "%s module" verb) predicate)))))))

    ;;----------------------------------------------------------------
    ;; Git Hooks - `magit-git.el:3218'
    ;;------------------------------------------------------------------
    ;;
    ;; Both are for emacsclient: a Git hook script runs
    ;; `magit-run-git-hook NAME ...' (`githooks/config'), which evaluates
    ;; `(magit-run-git-hook "NAME" ...)' in the editor and runs the Lisp
    ;; hook NAME. Emacs interns the string and reads the symbol's value;
    ;; `(schemacs hook-table)' is that name index here - a hook is
    ;; registered when it is declared (a `define-custom' with
    ;; `:type 'hook') or explicitly (`magit-common-git-post-commit-
    ;; functions', magit-commit.scm).
    ;;
    ;; **One departure**: Emacs overrides `message' for the hook's
    ;; duration so the hook's messages go to the client; this tree has
    ;; no function-cell override for a plain procedure, so the hook runs
    ;; with its messages going to the echo area.
    ;;
    ;;   (defun magit-run-git-hook (hook &rest args)
    ;;     (setq hook (intern hook))
    ;;     (when (and (boundp hook) (symbol-value hook))
    ;;       (magit--client-message "Running %s..." hook)
    ;;       (advice-add 'message :override #'magit--client-message)
    ;;       (unwind-protect (apply #'run-hook-with-args hook args)
    ;;         (advice-remove 'message #'magit--client-message))
    ;;       (magit--client-message "Running %s...done" hook))
    ;;     '---)
    ;;--------------------------------------------------------------

    (define (magit-run-git-hook hook . args)
      "Run the Lisp HOOK with the specified arguments ARGS.

ARGS are the arguments (a possibly empty list of strings), which
the Git hook was called with.  HOOK is a string naming a hook."
      ;; GNU Emacs's `magit-run-git-hook' (`magit-git.el:3218').
      (let ((symbol (string->symbol hook)))
        (let ((value (and (hook-name-bound? symbol)
                          (hook-name-value symbol))))
          ;; Emacs's `(and (boundp hook) (symbol-value hook))': an
          ;; unregistered or empty hook is a quiet no-op.
          (when (and value (not (null? value)))
            (magit--client-message "Running %s..." hook)
            (apply run-hook-with-args value args)
            (magit--client-message "Running %s...done" hook))))
      '---)

    (define (magit--client-message format-string . args)
      ;; GNU Emacs's `magit--client-message' (`magit-git.el:3237').
      ;; See `server-process-filter'.
      (let ((msg (format "-print %s\n"
                         (server-quote-arg
                          (apply format-message format-string args)))))
        (dolist (client server-clients)
          (server-send-string client msg))))

    ;;----------------------------------------------------------------
    ;; The obsolete aliases - `magit-git.el:3247'
    ;;------------------------------------------------------------------

    (define-obsolete-function-alias
      magit-git-string-p magit-git-string "Magit 4.6.0")

    (define-obsolete-function-alias
      magit-rev-verify-commit magit-commit-p "Magit 4.6.0")

    (define-obsolete-function-alias
      magit-rev-hash magit-commit-p "Magit 4.6.0"
      "Return oid for REV if it names an existing commit, nil otherwise.
Instead use `magit-commit-p' or `magit-commit-oid'.")

    (define-obsolete-function-alias
      magit--abbrev-if-hash magit--abbrev-if-oid "Magit 4.6.0")

  ))
