;;; magit-repos.scm --- Listing repositories -*- scheme -*-
;;
;; A port of GNU Magit's `lisp/magit-repos.el' (4.7.2) in the file's
;; order: the options, the repository-list commands, the mode, the
;; columns and the readers.
;;
;; Adaptations, each named where it is made:
;;
;;  * The two commands that call a Magit library this tree has not
;;    ported (`magit-status-setup-buffer', `magit-dired-jump') and
;;    `find-file-other-frame' go through parameters whose defaults
;;    signal - Emacs's `declare-function' laziness in this tree's shape.
;;  * A column's inserter (and a flag-alist predicate) is a *symbol* in
;;    the option's data, as Emacs's `#'foo' is in a quoted default, and
;;    is resolved through `%repolist-column-functions' - this tree has
;;    no function obarray.
;;  * `magit-repolist-columns' is a `define-custom' parameter (the
;;    global value) plus the buffer-local accessor pair that Emacs's
;;    `setq-local' in `magit-repolist-setup' needs.
;;  * `hl-line-mode' is not ported, so `magit-repolist-mode-hook'
;;    defaults to the empty list where Emacs uses `(list #'hl-line-mode)'.
;;  * `default-directory' is a buffer-local slot here, not a dynamically
;;    bound variable, so the column functions are called inside
;;    `%with-default-directory', which binds the slot for the call.
;;--------------------------------------------------------------

(define-library (schemacs external magit magit-repos)
  (import
    (scheme base)
    (only (guile) cadr caddr)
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
    (only (schemacs external cond-let cond-let) cond-let)
    (schemacs external llama llama)
    (only (schemacs external magit magit-base)
          magit-completing-read magit-confirm magit-hook-custom-get)
    (only (schemacs external magit magit-git)
          magit-anything-modified-p magit-file-tracked-p
          magit-get-current-branch magit-get-push-branch
          magit-get-upstream-branch magit-git-repo-p magit-git-string
          magit-list-local-branches magit-list-stashes
          magit-main-branch-names magit-rev-diff-count magit-rev-format
          magit-staged-files magit-toplevel
          magit-unstaged-files magit-untracked-files)
    (only (schemacs external magit magit-mode)
          magit-generate-buffer-name-function magit-uniquify-buffer-names
          ;; `magit-status-setup-buffer' is magit-status's, carried in
          ;; magit-mode until that library lands; the seam comes with it
          ;; (this file kept its own copy until 2026-12-08).
          magit-status-setup-buffer *magit-status-setup-buffer-function*)
    (only (schemacs external magit magit-process)
          magit-run-git *magit-credential-hook*)
    (only (schemacs external magit magit-section)
          magit--propertize-face magit--put-face)
    (only (schemacs core tabulated-list)
          tabulated-list-mode tabulated-list-mode-map
          tabulated-list-format set!tabulated-list-format
          tabulated-list-entries set!tabulated-list-entries
          tabulated-list-padding set!tabulated-list-padding
          tabulated-list-sort-key set!tabulated-list-sort-key
          tabulated-list-revert-hook set!tabulated-list-revert-hook
          tabulated-list-init-header tabulated-list-print
          tabulated-list-get-id tabulated-list-put-tag)
    (only (schemacs core seq) seq-map-indexed seq-some)
    (only (schemacs core derived) define-derived-mode derived-mode-p)
    (only (schemacs custom) define-custom)
    (only (schemacs command) define-command)
    (only (schemacs buffer)
          *current-buffer* buffer-local-value current-buffer
          get-buffer-create set!buffer-default-directory
          set-buffer-local-value! local-variable-p with-current-buffer
          default-directory major-mode)
    (only (schemacs files)
          abbreviate-file-name dir-locals--all-files
          directory-files-no-dot-files-regexp file-relative-name
          locate-dominating-file hack-local-variables
          read-directory-name read-file-name)
    (only (schemacs fileio)
          directory-file-name expand-file-name file-directory-p
          file-exists-p file-name-as-directory file-name-nondirectory
          file-accessible-directory-p file-readable-p)
    (only (schemacs diredc) directory-files)
    (only (schemacs dired) dired-get-filename)
    (only (schemacs editfns)
          message forward-line goto-char point-min
          bobp eobp char-after save-excursion)
    (only (schemacs subr) run-hooks delete-dups flatten-tree version<
          user-error assq-delete-all kbd)
    (only (schemacs fns) length= nreverse %substring identity
          make-hash-table gethash puthash maphash)
    (only (schemacs data) string-to-number number-to-string)
    (only (schemacs search)
          string-match match-string-no-properties match-beginning match-end
          save-match-data)
    (only (schemacs uniquify) uniquify-separator)
    (only (schemacs keymap)
          define-key make-sparse-keymap set-keymap-parent)
    (only (schemacs window) switch-to-buffer)
    (only (schemacs minibuffer) read-from-minibuffer))

  (export *magit-repository-directories* magit-repolist-mode-hook
          *magit-repolist-columns* magit-repolist-columns
          set!magit-repolist-columns
          *magit-repolist-column-flag-alist* *magit-repolist-sort-key*
          magit-list-repositories magit-repolist-mode
          magit-repolist-mode-map magit-repolist-refresh
          magit-repolist-setup magit-repolist-setup-1
          magit-repolist-status magit-repolist-mark magit-repolist-unmark
          magit-repolist-fetch magit-repolist-find-file-other-frame
          magit-repolist-make-sorter
          magit-repolist-column-ident magit-repolist-column-path
          magit-repolist-column-version magit-repolist-version<
          magit-repolist-column-branch magit-repolist-column-upstream
          magit-repolist-column-flag magit-repolist-column-flags
          magit-repolist-column-unpulled-from-upstream
          magit-repolist-column-unpulled-from-pushremote
          magit-repolist-column-unpushed-to-upstream
          magit-repolist-column-unpushed-to-pushremote
          magit-repolist-column-branches magit-repolist-column-stashes
          magit-repolist-insert-count
          magit-read-repository magit-list-repos magit-list-repos-1
          magit-list-repos-uniquify magit-repos-alist
          register-repolist-column-function!
          *magit-status-setup-buffer-function*
          *magit-dired-jump-function*
          *magit-find-file-other-frame-function*)

  (begin

    ;;----------------------------------------------------------------
    ;; Options - `magit-repos.el:39'-`:161'
    ;;----------------------------------------------------------------

    (define-custom *magit-repository-directories* '()
      "List of directories that are or contain Git repositories.

Each element has the form (DIRECTORY . DEPTH).  DIRECTORY has to be a
directory or a directory file-name, a string.  DEPTH, is an integer, its
absolute value specifies the maximum depth to look for Git repositories.
If it is 0, only add DIRECTORY itself.  If it is positive, do not list
nested repositories.  If it is negative, descend into repositories as
for any other directory.

This option controls which repositories are being listed by
`magit-list-repositories'.  It also affects `magit-status'
\\(which see) in potentially surprising ways."
      :group 'magit-essentials
      :type '(repeat (cons directory (integer :tag "Depth"))))

    (define-custom magit-repolist-mode-hook '()
      "Hook run after entering Magit-Repolist mode."
      :group 'magit-repolist
      :type 'hook
      :get magit-hook-custom-get
      :options '())

    (define %repolist-column-functions '())

    (define (register-repolist-column-function! symbol proc)
      ;; Emacs resolves FOO in `#'FOO' through the obarray; here a
      ;; symbol in an option's data is looked up in this table.
      (set! %repolist-column-functions
            (cons (cons symbol proc)
                  (assq-delete-all symbol %repolist-column-functions))))

    (define (repolist-column-fn fn)
      (cond ((procedure? fn) fn)
            ((symbol? fn) (let ((cell (assq fn %repolist-column-functions)))
                            (and cell (cdr cell))))
            (else #f)))

    (define-custom *magit-repolist-columns*
      (list (list "Name" 25 'magit-repolist-column-ident '())
            (list "Version" 25 'magit-repolist-column-version
                  '((:sort magit-repolist-version<)))
            (list "B<U" 3 'magit-repolist-column-unpulled-from-upstream
                  '((:right-align #t) (:sort <)))
            (list "B>U" 3 'magit-repolist-column-unpushed-to-upstream
                  '((:right-align #t) (:sort <)))
            (list "Path" 99 'magit-repolist-column-path '()))
      "List of columns displayed by `magit-list-repositories'.

Each element has the form (HEADER WIDTH FORMAT PROPS).

HEADER is the string displayed in the header.  WIDTH is the width
of the column.  FORMAT is a function that is called with one
argument, the repository identification (usually its basename),
and with `default-directory' bound to the toplevel of its working
tree.  It has to return a string to be inserted or nil.  PROPS is
an alist that supports the keys `:right-align', `:pad-right' and
`:sort'."
      :group 'magit-repolist
      :type '(repeat (list :tag "Column"
                           (string :tag "Header Label")
                           (integer :tag "Column Width")
                           (function :tag "Inserter Function")
                           (repeat :tag "Properties"
                                   (list (choice :tag "Property"
                                                 (const :right-align)
                                                 (const :pad-right)
                                                 (const :sort)
                                                 (symbol))
                                         (sexp :tag "Value"))))))

    ;; The buffer-local accessor pair: Emacs's setup does
    ;; `(setq-local magit-repolist-columns columns)'.
    (define (magit-repolist-columns . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'magit-repolist-columns
                            (*magit-repolist-columns*))))
    (define (set!magit-repolist-columns value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'magit-repolist-columns value)))

    (define-custom *magit-repolist-column-flag-alist*
      (list (cons 'magit-untracked-files "N")
            (cons 'magit-unstaged-files "U")
            (cons 'magit-staged-files "S"))
      "Association list of predicates and flags for `magit-repolist-column-flag'.

Each element is of the form (FUNCTION . FLAG).  Each FUNCTION is
called with no arguments, with `default-directory' bound to the
top level of a repository working tree, until one of them returns
a non-nil value.  FLAG corresponding to that function is returned
as the value of `magit-repolist-column-flag'."
      :group 'magit-repolist
      :type '(alist :key-type (function :tag "Predicate Function")
                    :value-type (string :tag "Flag")))

    (define-custom *magit-repolist-sort-key* '("Path")
      "Initial sort key for buffer created by `magit-list-repositories'.
If nil, no additional sorting is performed.  Otherwise, this
should be a cons cell (NAME . FLIP).  NAME is a string matching
one of the column names in `magit-repolist-columns'.  FLIP, if
non-nil, means to invert the resulting sort."
      :group 'magit-repolist
      :type '(choice (const nil)
                     (cons (string :tag "Column name")
                           (boolean :tag "Flip order"))))

    (define (%repolist-flip key)
      ;; `("Path")' is Emacs's `("Path" . nil)'.
      (and (pair? key) (pair? (cdr key)) (cdr key)))

    ;;----------------------------------------------------------------
    ;; List Repositories / List Commands
    ;;----------------------------------------------------------------

    (define *magit-dired-jump-function* (make-parameter #f))
    (define *magit-find-file-other-frame-function* (make-parameter #f))

    (define-command (magit-list-repositories . rest)
      "Display a list of repositories.

Use option `magit-repository-directories' to control which repositories
are displayed.  Use \".dir-locals.scm\" to specify a different set of
repositories to be listed, when invoked from below a certain directory.
With a prefix argument, always display the global list."
      (interactive "P")
      (magit-repolist-setup (*magit-repolist-columns*)
                            (and (pair? rest) (car rest))))



    (define-command (magit-repolist-status . rest)
      "Show the status for the repository at point."
      (interactive)
      (let ((id (tabulated-list-get-id)))
        (if id
            (magit-status-setup-buffer (expand-file-name id))
            (user-error "There is no repository at point"))))

    (define-command (magit-repolist-mark)
      "Mark a repository and move to the next line."
      (interactive)
      (magit-repolist--ensure-padding)
      (tabulated-list-put-tag "*" #t))

    (define-command (magit-repolist-unmark)
      "Unmark a repository and move to the next line."
      (interactive)
      (tabulated-list-put-tag " " #t))

    (define-command (magit-repolist-fetch repos)
      "Fetch all marked or listed repositories."
      (interactive (list (magit-repolist--get-repos #\*)))
      (run-hooks (*magit-credential-hook*))
      (magit-repolist--mapc (lambda () (magit-run-git "remote" "update"))
                            repos "Fetching in %s..."))

    (define-command (magit-repolist-find-file-other-frame repos file)
      "Find a file in all marked or listed repositories."
      (interactive (list (magit-repolist--get-repos #\*)
                         (read-from-minibuffer
                          "Find file in repositories: ")))
      (magit-repolist--mapc
       (lambda ()
         (if (*magit-find-file-other-frame-function*)
             ((*magit-find-file-other-frame-function*) file)
             (user-error "find-file-other-frame is not ported")))
       repos))

    (define (magit-repolist--ensure-padding)
      "Set `tabulated-list-padding' to 2, unless that is already non-zero."
      (when (= (tabulated-list-padding) 0)
        (set!tabulated-list-padding 2)
        (tabulated-list-init-header)
        (tabulated-list-print #t)))

    (define (magit-repolist--get-repos . rest)
      "Return marked repositories or `all' if none are marked."
      (let ((char (and (pair? rest) (car rest))))
        (or (magit-repolist--marked-repos char)
            (if (magit-confirm 'repolist-all
                  "Nothing selected.  Act on ALL displayed repositories")
                'all
                (user-error "Abort")))))

    (define (magit-repolist--marked-repos . rest)
      "Return marked repositories.
If optional CHAR is non-nil, then only return repositories marked with it."
      (let ((char (and (pair? rest) (car rest)))
            (%list '()))
        (save-excursion
          (goto-char (point-min))
          (let loop ()
            (unless (eobp)
              (let ((c (char-after)))
                (unless (char=? c #\space)
                  (if char
                      (when (char=? c char)
                        (set! %list (cons (tabulated-list-get-id) %list)))
                      (set! %list
                            (cons (cons c (tabulated-list-get-id)) %list)))))
              (forward-line)
              (loop))))
        %list))

    (define (magit-repolist--mapc fn repos . rest)
      "Apply FN to each directory in REPOS for side effects only."
      (let ((msg (and (pair? rest) (car rest)))
            (base (default-directory)))
        (let ((repos
               (if (eq? repos 'all)
                   (let ((acc '()))
                     (save-excursion
                       (goto-char (point-min))
                       (let loop ()
                         (unless (eobp)
                           (set! acc (cons (tabulated-list-get-id) acc))
                           (forward-line)
                           (loop))))
                     (nreverse acc))
                   (map (lambda (r) (if (pair? r) (cdr r) r)) repos))))
          (let ((len (length repos)) (i 0))
            (for-each
             (lambda (repo)
               (set! i (+ i 1))
               (let ((directory
                      (file-name-as-directory
                       (expand-file-name repo base))))
                 (%with-default-directory
                  directory
                  (lambda ()
                    (if msg
                        (let ((text (string-append
                                     "(" (number-to-string i) "/"
                                     (number-to-string len) ") "
                                     (%format-directory-message
                                      msg directory))))
                          (message text)
                          (fn)
                          (message (string-append text "done")))
                        (fn))))))
             repos)))))

    (define (%format-directory-message msg directory)
      ;; Emacs's `(format msg default-directory)'; MSG holds at most one
      ;; "%s" here.
      (let ((at (%string-index-of "%s" msg)))
        (if at
            (string-append (%substring msg 0 at) directory
                           (%substring msg (+ at 2) (string-length msg)))
            msg)))

    (define (%string-index-of needle haystack)
      (let ((n (string-length needle)) (h (string-length haystack)))
        (let loop ((i 0))
          (cond ((> (+ i n) h) #f)
                ((string=? (%substring haystack i (+ i n)) needle) i)
                (else (loop (+ i 1)))))))

    (define (%with-default-directory directory thunk)
      (let ((buffer (current-buffer))
            (saved (default-directory)))
        (dynamic-wind
          (lambda () (set!buffer-default-directory buffer directory))
          thunk
          (lambda () (set!buffer-default-directory buffer saved)))))

    ;;----------------------------------------------------------------
    ;; Mode - `magit-repos.el:255'-`:283'
    ;;----------------------------------------------------------------

    (define magit-repolist-mode-map (make-sparse-keymap))

    (define-derived-mode (magit-repolist-mode tabulated-list-mode "Repos"
                          magit-repolist-mode-map magit-repolist-mode-hook)
      "Major mode for browsing a list of Git repositories."
      (set-buffer-local-value! (current-buffer) 'x-stretch-cursor #f)
      (set!tabulated-list-padding 0)
      (set!tabulated-list-revert-hook (list magit-repolist-refresh #t))
      (set-buffer-local-value!
       (current-buffer) 'imenu-prev-index-position-function
       magit-repolist--imenu-prev-index-position)
      (set-buffer-local-value!
       (current-buffer) 'imenu-extract-index-name-function
       tabulated-list-get-id))

    (define (magit-repolist-setup columns . rest)
      (let ((force-global (and (pair? rest) (car rest))))
        (unless (pair? (*magit-repository-directories*))
          (user-error
           "You need to customize `magit-repository-directories' before you can list repositories"))
        (let ((dir (and (not force-global)
                        (local-variable-p 'magit-repository-directories
                                          (current-buffer))
                        (or (locate-dominating-file
                             (default-directory) dir-locals--all-files)
                            (default-directory)))))
          (with-current-buffer
              (get-buffer-create
               (if dir
                   (parameterize ((magit-uniquify-buffer-names #f))
                     ((magit-generate-buffer-name-function)
                      'magit-repolist-mode))
                   "*Magit Repositories*"))
            (set!buffer-default-directory (current-buffer)
                                        (or dir (expand-file-name "~")))
            (magit-repolist-mode)
            (set!magit-repolist-columns columns (current-buffer))
            (when dir (hack-local-variables 'only))
            (magit-repolist-setup-1)
            (magit-repolist-refresh)
            (switch-to-buffer (current-buffer))))))

    (define (magit-repolist-setup-1)
      (unless (tabulated-list-sort-key)
        (let* ((key (*magit-repolist-sort-key*))
               (column (and (pair? key) (car key)))
               (flip (%repolist-flip key))
               (columns (magit-repolist-columns)))
          (set!tabulated-list-sort-key
           (cons (or (and column (assoc column columns)
                          (car (assoc column columns)))
                     (car (car columns)))
                 flip))))
      (set!tabulated-list-format
       (list->vector
        (seq-map-indexed
         (lambda (column idx)
           (let* ((title (car column))
                  (width (cadr column))
                  (props (and (>= (length column) 4) (list-ref column 3)))
                  (sort-set (assoc ':sort props))
                  (sort-fn (and sort-set (cadr sort-set))))
             (append
              (list title width
                    (cond ((eq? sort-fn '<)
                           (magit-repolist-make-sorter
                            < string-to-number idx))
                          ((eq? sort-fn 'magit-repolist-version<)
                           (magit-repolist-make-sorter
                            magit-repolist-version< identity idx))
                          (sort-fn sort-fn)
                          (sort-set #f)
                          (else #f)))
              (flatten-tree props))))
         (magit-repolist-columns)))))

    (define (magit-repolist-refresh)
      (set!tabulated-list-entries
       (map magit-repolist--format-entry
            (magit-list-repos-uniquify
             (map (lambda (dir)
                    (cons (file-name-nondirectory
                           (directory-file-name dir))
                          dir))
                  (magit-list-repos)))))
      (message "Listing repositories...")
      (tabulated-list-init-header)
      (tabulated-list-print #t)
      (message "Listing repositories...done"))

    (define (magit-repolist--format-entry entry)
      (let ((id (car entry))
            (directory (cdr entry)))
        (%with-default-directory
         directory
         (lambda ()
           (list directory
                 (list->vector
                  (map (lambda (column)
                         (let* ((title (car column))
                                (width (cadr column))
                                (fn (caddr column))
                                (props (and (>= (length column) 4)
                                            (list-ref column 3)))
                                (spec (append
                                       (list (list ':id id)
                                             (list ':title title)
                                             (list ':width width))
                                       props))
                                (proc (repolist-column-fn fn)))
                           (or (and proc (proc spec)) "")))
                       (magit-repolist-columns))))))))

    (define (magit-repolist--imenu-prev-index-position)
      (and (not (bobp)) (forward-line -1)))

    ;;----------------------------------------------------------------
    ;; Columns - `magit-repos.el:360'-`:527'
    ;;----------------------------------------------------------------

    (define (magit-repolist-make-sorter sort-predicate convert-cell column-idx)
      "Return a function suitable as a sorter for tabulated lists."
      (lambda (a b)
        (sort-predicate
         (convert-cell (vector-ref (cadr a) column-idx))
         (convert-cell (vector-ref (cadr b) column-idx)))))

    (define (magit-repolist-column-ident spec)
      "Insert the identification of the repository.
Usually this is just its basename."
      (let ((cell (assq ':id spec)))
        (and cell (cadr cell))))

    (define (magit-repolist-column-path spec)
      "Insert the absolute path of the repository."
      (abbreviate-file-name (default-directory)))

    (define magit-repolist-column-version-regexp
      "\\(?1:-\\(?2:[0-9]*\\)\\(?3:-g[a-z0-9]*\\)\\)?\\(?:-\\(?4:dirty\\)\\)?\\'")

    (define (magit-repolist-column-version spec)
      "Insert a description of the repository's `HEAD' revision."
      (let ((v (magit-git-string "describe" "--tags" "--dirty")))
        (if v
            (save-match-data
              (when (string-match magit-repolist-column-version-regexp v)
                (magit--put-face (match-beginning 0) (match-end 0)
                                 'shadow v)
                (when (match-end 2)
                  (magit--put-face (match-beginning 2) (match-end 2)
                                   'bold v))
                (when (match-end 4)
                  (magit--put-face (or (match-beginning 3)
                                       (match-beginning 4))
                                   (match-end 4) 'error v)))
              (if (string-match "\\`[0-9]" v)
                  (string-append " " v)
                  v))
            (let ((v (magit-rev-format "#%cd-g%h" #f
                                       "--date=format:%Y%m%d")))
              (when v
                (magit--put-face 0 (string-length v) 'shadow v)
                (if (magit-anything-modified-p)
                    (let ((v (string-append v "-dirty")))
                      (magit--put-face 9 (string-length v) 'error v)
                      v)
                    v))))))

    (define (magit-repolist-version< a b)
      (save-match-data
       (let ((re "[0-9]+\\(\\.[0-9]*\\)*"))
         (let ((a (and (string-match re a)
                       (match-string-no-properties 0 a)))
               (b (and (string-match re b)
                       (match-string-no-properties 0 b))))
           (cond ((and a b) (version< a b))
                 (b #f)
                 (else #t))))))

    (define (magit-repolist-column-branch spec)
      "Insert the current branch."
      (if (file-exists-p ".git")
          (let ((branch (magit-get-current-branch)))
            (if (member branch magit-main-branch-names)
                (magit--propertize-face branch 'shadow)
                branch))
          (magit--propertize-face "(unpopulated)" 'warning)))

    (define (magit-repolist-column-upstream spec)
      "Insert the upstream branch of the current branch."
      (magit-get-upstream-branch))

    (define (magit-repolist-column-flag spec)
      "Insert a flag as specified by `magit-repolist-column-flag-alist'."
      (seq-some (lambda (pair)
                  (let ((proc (repolist-column-fn (car pair))))
                    (and proc (proc) (cdr pair))))
                (*magit-repolist-column-flag-alist*)))

    (define (magit-repolist-column-flags spec)
      "Insert all flags as specified by `magit-repolist-column-flag-alist'."
      (apply string-append
             (map (lambda (pair)
                    (let ((proc (repolist-column-fn (car pair))))
                      (if (and proc (proc)) (cdr pair) " ")))
                  (*magit-repolist-column-flag-alist*))))

    (define (magit-repolist-column-unpulled-from-upstream spec)
      (let ((up (magit-get-upstream-branch)))
        (and up
             (magit-repolist-insert-count
              (cadr (magit-rev-diff-count "HEAD" up)) spec))))

    (define (magit-repolist-column-unpulled-from-pushremote spec)
      (let ((push (magit-get-push-branch #f #t)))
        (and push
             (magit-repolist-insert-count
              (cadr (magit-rev-diff-count "HEAD" push)) spec))))

    (define (magit-repolist-column-unpushed-to-upstream spec)
      (let ((up (magit-get-upstream-branch)))
        (and up
             (magit-repolist-insert-count
              (car (magit-rev-diff-count "HEAD" up)) spec))))

    (define (magit-repolist-column-unpushed-to-pushremote spec)
      (let ((push (magit-get-push-branch #f #t)))
        (and push
             (magit-repolist-insert-count
              (car (magit-rev-diff-count "HEAD" push)) spec))))

    (define (magit-repolist-column-branches spec)
      (magit-repolist-insert-count
       (length (magit-list-local-branches))
       (cons (cons ':normal-count 1) spec)))

    (define (magit-repolist-column-stashes spec)
      (magit-repolist-insert-count (length (magit-list-stashes)) spec))

    (define (magit-repolist-insert-count n spec)
      ;; Emacs's `(cadr (assq ...))' answers nil for an absent key;
      ;; Scheme's `cadr' of `#f' would raise.
      (let ((width (assq ':width spec))
            (normal (assq ':normal-count spec)))
        (magit--propertize-face
         (if (and (> n 9) (and width (= (cadr width) 1)))
             "+"
             (number-to-string n))
         (if (> n (if normal (cadr normal) 0)) 'bold 'shadow))))

    ;;----------------------------------------------------------------
    ;; Read Repository - `magit-repos.el:529'-`:603'
    ;;----------------------------------------------------------------

    (define-command (magit-read-repository . rest)
      "Read a Git repository in the minibuffer, with completion."
      (interactive)
      (let ((read-directory-name-arg (and (pair? rest) (car rest))))
        (let ((repos (and (not read-directory-name-arg)
                          (pair? (*magit-repository-directories*))
                          (magit-repos-alist))))
          (if repos
              (let* ((reply (magit-completing-read
                             "Git repository" repos #f 'any #f #f
                             (and (derived-mode-p 'dired-mode)
                                  (let ((path (dired-get-filename #f #t)))
                                    (and path
                                         (magit-git-repo-p path)
                                         (let ((name (file-relative-name path)))
                                           (if (member (cdr (assoc name repos))
                                                       (list path #f))
                                               name
                                               path)))))))
                     (cell (assoc reply repos)))
                (file-name-as-directory
                 (or (and cell (cdr cell))
                     (if (file-directory-p reply)
                         (expand-file-name reply)
                         (user-error
                          "Not a repository or a directory: ~a" reply)))))
              (file-name-as-directory
               (read-directory-name "Git repository: "
                                    (or (magit-toplevel)
                                        (default-directory))))))))

    (define (magit-list-repos)
      (let loop ((rest (*magit-repository-directories*)) (acc '()))
        (if (null? rest)
            (nreverse acc)
            (let* ((entry (car rest))
                   (dir (car entry))
                   (depth (cdr entry))
                   (found (magit-list-repos-1 dir (abs depth) (< depth 0))))
              (loop (cdr rest) (append (nreverse found) acc))))))

    (define (magit-list-repos-1 directory depth nested)
      (let ((repop (file-readable-p (expand-file-name ".git" directory))))
        (append
         (if repop (list (file-name-as-directory directory)) '())
         (if (and (> depth 0)
                  (or nested (not repop))
                  (file-accessible-directory-p directory))
             (let loop
                 ((files (directory-files
                          directory #t directory-files-no-dot-files-regexp #t))
                  (acc '()))
               (if (null? files)
                   (apply append (nreverse acc))
                   (loop (cdr files)
                         (cons (if (file-directory-p (car files))
                                   (magit-list-repos-1 (car files)
                                                       (- depth 1) nested)
                                   '())
                               acc))))
             '()))))

    (define (magit-list-repos-uniquify alist)
      (let ((result '())
            (dict (make-hash-table ':test 'equal)))
        (for-each
         (lambda (a)
           (puthash (car a)
                    (cons (cdr a) (or (gethash (car a) dict) '()))
                    dict))
         (delete-dups alist))
        (maphash
         (lambda (key value)
           (if (length= value 1)
               (set! result (cons (cons key (car value)) result))
               (set! result
                     (append
                      result
                      (magit-list-repos-uniquify
                       (map (lambda (v)
                              (cons (string-append
                                     key
                                     (let ((sep (uniquify-separator)))
                                       (if sep sep "\\"))
                                     (file-name-nondirectory
                                      (directory-file-name
                                       (%substring
                                        v 0 (- (+ 1 (string-length key)))))))
                                    v))
                            value))))))
         dict)
        result))

    (define (magit-repos-alist)
      (magit-list-repos-uniquify
       (map (lambda (dir)
              (cons (file-name-nondirectory (directory-file-name dir)) dir))
            (magit-list-repos))))

    ;;----------------------------------------------------------------
    ;; The registries and the bindings
    ;;----------------------------------------------------------------

    (register-repolist-column-function! 'magit-repolist-column-ident
                                        magit-repolist-column-ident)
    (register-repolist-column-function! 'magit-repolist-column-path
                                        magit-repolist-column-path)
    (register-repolist-column-function! 'magit-repolist-column-version
                                        magit-repolist-column-version)
    (register-repolist-column-function! 'magit-repolist-column-branch
                                        magit-repolist-column-branch)
    (register-repolist-column-function! 'magit-repolist-column-upstream
                                        magit-repolist-column-upstream)
    (register-repolist-column-function! 'magit-repolist-column-flag
                                        magit-repolist-column-flag)
    (register-repolist-column-function! 'magit-repolist-column-flags
                                        magit-repolist-column-flags)
    (register-repolist-column-function!
     'magit-repolist-column-unpulled-from-upstream
     magit-repolist-column-unpulled-from-upstream)
    (register-repolist-column-function!
     'magit-repolist-column-unpulled-from-pushremote
     magit-repolist-column-unpulled-from-pushremote)
    (register-repolist-column-function!
     'magit-repolist-column-unpushed-to-upstream
     magit-repolist-column-unpushed-to-upstream)
    (register-repolist-column-function!
     'magit-repolist-column-unpushed-to-pushremote
     magit-repolist-column-unpushed-to-pushremote)
    (register-repolist-column-function! 'magit-repolist-column-branches
                                        magit-repolist-column-branches)
    (register-repolist-column-function! 'magit-repolist-column-stashes
                                        magit-repolist-column-stashes)
    (register-repolist-column-function! 'magit-repolist-version<
                                        magit-repolist-version<)
    (register-repolist-column-function! 'magit-untracked-files
                                        magit-untracked-files)
    (register-repolist-column-function! 'magit-unstaged-files
                                        magit-unstaged-files)
    (register-repolist-column-function! 'magit-staged-files
                                        magit-staged-files)

    (set-keymap-parent magit-repolist-mode-map tabulated-list-mode-map)
    (define-key magit-repolist-mode-map (kbd "C-m") magit-repolist-status)
    (define-key magit-repolist-mode-map (kbd "m") magit-repolist-mark)
    (define-key magit-repolist-mode-map (kbd "u") magit-repolist-unmark)
    (define-key magit-repolist-mode-map (kbd "f") magit-repolist-fetch)
    (define-key magit-repolist-mode-map (kbd "5")
                magit-repolist-find-file-other-frame)

    ))
