(define-library (schemacs uniquify)
  ;; GNU Emacs's `lisp/uniquify.el', the whole file.
  ;;
  ;; Emacs 31 does not advise `rename-buffer` or `create-file-buffer`:
  ;; `buffer.c:1742` and `files.el:2348` call the two functions below
  ;; directly.  This tree's `rename-buffer` is in buffer.scm, below this
  ;; library, so it reaches `uniquify--rename-buffer-advice` through the
  ;; seam `*uniquify--rename-buffer-advice-function*`, which this library
  ;; installs as it loads.  `create-file-buffer` is in files.scm, which
  ;; imports this library and calls the advice itself, as files.el does.
  ;;
  ;; **`uniquify-item` is a plain Scheme record.**  Emacs makes it with
  ;; `cl-defstruct`; this tree does not carry that macro (the same
  ;; choice `text-property-search.scm` made).
  ;;
  ;; **`uniquify-list-buffers-directory-modes`** is a `defvar` in Emacs
  ;; that Magit `cl-pushnew`s.  A cross-module `set!` of a plain define
  ;; is folded at compile time here, so the variable is carried as a
  ;; reader and a `set!` writer.
  ;;--------------------------------------------------------------

  (import (scheme base)
          (scheme char)
          (only (schemacs buffer)
                current-buffer buffer-list buffer-name buffer-live-p
                get-buffer with-current-buffer set-buffer save-current-buffer
                buffer-local-value set-buffer-local-value! kill-local-variable
                rename-buffer *kill-buffer-hook* buffer-file-name major-mode
                *uniquify--rename-buffer-advice-function*)
          (only (schemacs command) define-command)
          (only (schemacs custom)
                define-custom custom-initialize-default defgroup)
          (only (schemacs core byte-run) define-obsolete-variable-alias)
          (only (schemacs fns)
                concat %length mapconcat sort copy-sequence string-lessp
                make-hash-table gethash puthash remhash nth)
          (only (schemacs subr) delq add-hook)
          (only (schemacs fileio)
                expand-file-name file-name-directory file-name-nondirectory
                directory-file-name file-directory-p)
          (only (schemacs xdisp) file-remote-p)
          (only (schemacs search) string-match)
          (only (schemacs textprop) put-text-property)
          (only (schemacs intervals) get put))

  (export uniquify-buffer-name-style uniquify-after-kill-buffer-flag
          uniquify-ignore-buffers-re uniquify-min-dir-content
          uniquify-separator uniquify-trailing-separator-flag
          uniquify-strip-common-suffix uniquify-dirname-transform
          uniquify-list-buffers-directory-modes
          set!uniquify-list-buffers-directory-modes
          uniquify--buffer-refresh uniquify--set-option
          uniquify-buffer-base-name uniquify-rationalize-file-buffer-names
          uniquify-buffer-file-name uniquify-rerationalize-w/o-cb
          uniquify-rationalize uniquify-item-greaterp
          uniquify-rationalize-a-list uniquify-get-proposed-name
          uniquify-rationalize-conflicting-sublist uniquify-rename-buffer
          uniquify-get-unique-names uniquify-maybe-rerationalize-w/o-cb
          uniquify-kill-buffer-function uniquify--rename-buffer-advice
          uniquify--create-file-buffer-advice uniquify-unload-function
          uniquify-managed set!uniquify-managed
          uniquify-make-item uniquify-item-base uniquify-item-dirname
          uniquify-item-buffer uniquify-item-proposed
          set!uniquify-item-dirname set!uniquify-item-proposed)

  (begin

    ;;----------------------------------------------------------------
    ;; User-visible variables
    ;;----------------------------------------------------------------

    (defgroup uniquify ()
      "Unique buffer names dependent on file name."
      :group 'files)

    (define (uniquify--buffer-refresh)
      ;; GNU Emacs's `uniquify--buffer-refresh' (`uniquify.el:92'):
      ;; "Refreshes all `uniquify'-managed buffers with current options."
      (when (uniquify-buffer-name-style)
        (save-current-buffer
         (lambda ()
           (for-each (lambda (buffer)
                       (set-buffer buffer)
                       (when (pair? (uniquify-managed))
                         (rename-buffer (uniquify-buffer-base-name) 'unique)))
                     (buffer-list))))))

    (define (uniquify--set-option symbol value)
      ;; GNU Emacs's `uniquify--set-option' (`uniquify.el:101').  The
      ;; C's `(featurep 'uniquify)` guard is about unloading the
      ;; library; a Scheme library is loaded or not, so it is always
      ;; false here.
      (if (get symbol 'custom-writer)
          ((get symbol 'custom-writer) symbol value)
          #f)
      (uniquify--buffer-refresh))

    (define-custom uniquify-buffer-name-style
      'post-forward-angle-brackets
      "How to construct unique buffer names for files with the same base name.
The value can be one of: `forward', `reverse', `post-forward',
`post-forward-angle-brackets', or nil."
      :type '(radio (const forward)
                    (const reverse)
                    (const post-forward)
                    (const post-forward-angle-brackets)
                    (function :tag "Other")
                    (const :tag "numeric suffixes" nil))
      :initialize custom-initialize-default
      :set uniquify--set-option)

    (define-custom uniquify-after-kill-buffer-flag
      #t
      "If non-nil, rerationalize buffer names after a buffer has been killed."
      :type 'boolean)

    ;; The alias shares the parameter object, so it is declared after it
    ;; exists (Emacs's `defvaralias` can name an unbound variable; a
    ;; Scheme `define` cannot).
    (define-obsolete-variable-alias uniquify-after-kill-buffer-p
      uniquify-after-kill-buffer-flag "31.1")

    (define-custom uniquify-ignore-buffers-re
      #f
      "Regular expression matching buffer names that should not be uniquified."
      :type '(choice (const :tag "Uniquify all buffers" nil) regexp)
      :initialize custom-initialize-default
      :set uniquify--set-option)

    (define-custom uniquify-min-dir-content
      0
      "Minimum number of directory name components included in buffer name."
      :type 'integer
      :initialize custom-initialize-default
      :set uniquify--set-option)

    (define-custom uniquify-separator
      #f
      "String separator for buffer name components."
      :type '(choice (const nil) string)
      :initialize custom-initialize-default
      :set uniquify--set-option)

    (define-custom uniquify-trailing-separator-flag
      #f
      "Non-nil means add a file name separator to Dired buffer names."
      :type 'boolean)

    ;; See the note on the other alias above.
    (define-obsolete-variable-alias uniquify-trailing-separator-p
      uniquify-trailing-separator-flag "31.1")

    (define-custom uniquify-strip-common-suffix
      #t
      "If non-nil, strip common directory suffixes of conflicting files."
      :type 'boolean
      :initialize custom-initialize-default
      :set uniquify--set-option)

    (define %uniquify-list-buffers-directory-modes
      '(dired-mode cvs-mode vc-dir-mode))

    (define (uniquify-list-buffers-directory-modes)
      ;; GNU Emacs's `uniquify-list-buffers-directory-modes'
      ;; (`uniquify.el:217'): the modes for which a buffer with no file
      ;; name takes its name from `list-buffers-directory'.  The writer
      ;; below is this tree's spelling for a cross-module `setq`.
      %uniquify-list-buffers-directory-modes)

    (define (set!uniquify-list-buffers-directory-modes value)
      (set! %uniquify-list-buffers-directory-modes value))

    (define-custom uniquify-dirname-transform
      (lambda (dirname) dirname)
      "Function to transform buffer's directory name when uniquifying buffer's name."
      :type 'function
      :initialize custom-initialize-default
      :set uniquify--set-option)

    ;;----------------------------------------------------------------
    ;; Utilities
    ;;----------------------------------------------------------------

    (define-record-type <uniquify-item>
      (uniquify-make-item* base dirname buffer proposed)
      uniquify-item?
      (base uniquify-item-base)
      (dirname uniquify-item-dirname set!uniquify-item-dirname)
      (buffer uniquify-item-buffer)
      (proposed uniquify-item-proposed set!uniquify-item-proposed))

    (define (uniquify-make-item base dirname buffer . args)
      ;; Emacs's `:constructor uniquify-make-item (base dirname buffer
      ;; &optional proposed)'.
      (uniquify-make-item* base dirname buffer
                           (if (pair? args) (car args) #f)))

    (define uniquify-possibly-resolvable #f)

    (define (uniquify-managed . args)
      ;; GNU Emacs's `uniquify-managed' (`uniquify.el:266'), a
      ;; `defvar-local': the list of items whose names this buffer's
      ;; name is part of.
      (buffer-local-value (if (pair? args) (car args) (current-buffer))
                          'uniquify-managed #f))

    (define (set!uniquify-managed buffer value)
      (set-buffer-local-value! buffer 'uniquify-managed value))

    ;; GNU Emacs's `(put 'uniquify-managed 'permanent-local t)`
    ;; (`uniquify.el:269'): the mode's `kill-all-local-variables` must not
    ;; erase it - a buffer visited by `find-file` runs its major mode
    ;; after `create-file-buffer` has recorded the list.
    (put 'uniquify-managed 'permanent-local #t)

    (define (uniquify-buffer-base-name)
      ;; GNU Emacs's `uniquify-buffer-base-name' (`uniquify.el:272').
      (let ((items (uniquify-managed)))
        (and items (uniquify-item-base (car items)))))

    ;;----------------------------------------------------------------
    ;; Main entry point
    ;;----------------------------------------------------------------

    (define-command (uniquify-rationalize-file-buffer-names base dirname newbuf)
      ;; GNU Emacs's `uniquify-rationalize-file-buffer-names'
      ;; (`uniquify.el:280').
      "Make file buffer names unique by adding segments from file name.
If `uniquify-min-dir-content' > 0, always pulls that many
file name elements.
Arguments BASE, DIRNAME, and NEWBUF specify the new buffer that causes
this rationalization."
      (interactive
       (list (let ((items (uniquify-managed)))
               (if items (uniquify-item-base (car items)) (buffer-name)))
             (uniquify-buffer-file-name (current-buffer))
             (current-buffer)))
      ;; Make sure we don't get confused by outdated uniquify-managed
      ;; info in this buffer.
      (with-current-buffer newbuf (set!uniquify-managed newbuf #f))
      (when dirname
        (set! dirname
              ((uniquify-dirname-transform)
               (expand-file-name (directory-file-name dirname))))
        (let ((fix-list (list (uniquify-make-item base dirname newbuf #f)))
              (items #f))
          (for-each
           (lambda (buffer)
             (when (and (not (and (uniquify-ignore-buffers-re)
                                  (string-match (uniquify-ignore-buffers-re)
                                                (buffer-name buffer))))
                        ;; Only try to rename buffers we actually manage.
                        (begin
                          (set! items (uniquify-managed buffer))
                          items)
                        (equal? base (uniquify-item-base (car items)))
                        ;; Don't re-add stuff we already have.
                        (not (memq (car items) fix-list)))
               (unless (pair? (cdr items))
                 ;; If there was no conflict, the buffer-name is equal to
                 ;; the base-name and we may have missed a rename-buffer;
                 ;; refresh the dirname of the uniquify-item.
                 (set!uniquify-item-dirname
                  (car items)
                  (uniquify-buffer-file-name (uniquify-item-buffer (car items))))
                 (unless (uniquify-item-dirname (car items))
                   (with-current-buffer (uniquify-item-buffer (car items))
                     (set!uniquify-managed (current-buffer) #f))
                   (set! items #f)))
               ;; Filter out dead buffers in uniquify-managed.
               (when items
                 (set! items
                       (delq #f
                             (map (lambda (item)
                                    (if (buffer-live-p (uniquify-item-buffer item))
                                        item
                                        #f))
                                  items)))
                 (let ((new-items '()))
                   (for-each (lambda (item)
                               (unless (memq item fix-list)
                                 (set! new-items (cons item new-items))))
                             items)
                   (set! fix-list (append fix-list new-items))))))
           (buffer-list))
          (uniquify-rationalize fix-list))))

    (define (uniquify-buffer-file-name buffer)
      ;; GNU Emacs's `uniquify-buffer-file-name' (`uniquify.el:345'):
      ;; "Return name of directory, file BUFFER is visiting, or nil if
      ;; none."
      (with-current-buffer buffer
        (let ((filename
               (or (buffer-file-name)
                   (if (memq (major-mode) (uniquify-list-buffers-directory-modes))
                       (buffer-local-value (current-buffer)
                                           'list-buffers-directory #f)
                       #f))))
          (if filename
              ((uniquify-dirname-transform)
               (directory-file-name
                (file-name-directory
                 (expand-file-name (directory-file-name filename)))))
              #f))))

    (define (uniquify-rerationalize-w/o-cb fix-list)
      ;; GNU Emacs's `uniquify-rerationalize-w/o-cb' (`uniquify.el:361').
      (let ((new-fix-list '()))
        (for-each (lambda (item)
                    (let ((buf (uniquify-item-buffer item)))
                      (unless (or (eq? buf (current-buffer))
                                  (not (buffer-live-p buf)))
                        (set! new-fix-list (cons item new-fix-list)))))
                  fix-list)
        (when (pair? new-fix-list)
          (uniquify-rationalize new-fix-list))))

    (define (uniquify-rationalize fix-list)
      ;; GNU Emacs's `uniquify-rationalize' (`uniquify.el:371').
      (for-each (lambda (item)
                  (with-current-buffer (uniquify-item-buffer item)
                    (set!uniquify-managed (current-buffer) fix-list)))
                fix-list)
      (uniquify-rationalize--generic fix-list
                                     uniquify-rename-buffer
                                     get-buffer))

    (define (uniquify-rationalize--generic fix-list rename-buffer-fn get-buffer-fn)
      ;; GNU Emacs's `uniquify-rationalize--generic' (`uniquify.el:379').
      (for-each
       (lambda (item)
         (with-current-buffer (uniquify-item-buffer item)
           ;; Refresh the dirnames and proposed names.
           (set!uniquify-item-proposed
            item
            (uniquify-get-proposed-name (uniquify-item-base item)
                                        (uniquify-item-dirname item)
                                        #f))))
       fix-list)
      ;; Strip any shared last directory names of the dirname.
      (when (and (pair? (cdr fix-list)) (uniquify-strip-common-suffix))
        (let ((strip #t))
          (let loop ()
            (let* ((base (file-name-nondirectory
                          (uniquify-item-dirname (car fix-list))))
                   (items fix-list)
                   (continue
                    (if (> (%length base) 0)
                        (let inner ((items items))
                          (cond ((or (not strip) (null? items)) strip)
                                ((not (equal? base
                                              (file-name-nondirectory
                                               (uniquify-item-dirname (car items)))))
                                 (set! strip #f)
                                 #f)
                                (else (inner (cdr items)))))
                        ;; Emacs's `(when (> (length base) 0) ... strip)':
                        ;; when BASE is empty the when answers nil and
                        ;; the outer while stops.  Answering STRIP here
                        ;; would loop for ever.
                        #f)))
              (when continue
                (let ((old fix-list))
                  (set! fix-list '())
                  (for-each
                   (lambda (item)
                     ;; Create new items because the old ones are kept
                     ;; (with the true dirname) for later
                     ;; rerationalizing.
                     (set! fix-list
                           (cons (uniquify-make-item
                                  (uniquify-item-base item)
                                  (let ((f (file-name-directory
                                            (uniquify-item-dirname item))))
                                    (and f (directory-file-name f)))
                                  (uniquify-item-buffer item)
                                  (uniquify-item-proposed item))
                                 fix-list)))
                   old))
                (loop))))))
      ;; If uniquify-min-dir-content is 0, this will end up just
      ;; passing fix-list to uniquify-rationalize-conflicting-sublist.
      (uniquify-rationalize-a-list fix-list #f
                                   rename-buffer-fn get-buffer-fn))

    (define (uniquify-item-greaterp item1 item2)
      ;; GNU Emacs's `uniquify-item-greaterp' (`uniquify.el:414').
      (string-lessp (uniquify-item-proposed item2)
                    (uniquify-item-proposed item1)))

    (define (uniquify-rationalize-a-list fix-list depth
                                        rename-buffer-fn get-buffer-fn)
      ;; GNU Emacs's `uniquify-rationalize-a-list' (`uniquify.el:418').
      (unless depth (set! depth (uniquify-min-dir-content)))
      (let ((conflicting-sublist '())
            (old-proposed "")
            (proposed #f))
        ;; Divide fix-list into items with same proposed names and pass
        ;; them to uniquify-rationalize-conflicting-sublist.
        (for-each
         (lambda (item)
           (set! proposed (uniquify-item-proposed item))
           (unless (equal? proposed old-proposed)
             (uniquify-rationalize-conflicting-sublist
              conflicting-sublist old-proposed depth
              rename-buffer-fn get-buffer-fn)
             (set! conflicting-sublist '()))
           (set! conflicting-sublist (cons item conflicting-sublist))
           (set! old-proposed proposed))
         (sort (copy-sequence fix-list) uniquify-item-greaterp))
        (uniquify-rationalize-conflicting-sublist
         conflicting-sublist old-proposed depth
         rename-buffer-fn get-buffer-fn)))

    (define (uniquify-get-proposed-name base dirname . args)
      ;; GNU Emacs's `uniquify-get-proposed-name' (`uniquify.el:438').
      (let ((depth (if (pair? args) (car args) #f))
            (extra-string '())
            (n #f))
        (unless depth (set! depth (uniquify-min-dir-content)))
        (unless (equal? (directory-file-name dirname) dirname)
          (error "Assertion failed: ~a" dirname))
        (set! n depth)
        (let loop ()
          (when (and (> n 0) dirname)
            (let ((file (file-name-nondirectory dirname)))
              (let ((d (file-name-directory dirname)))
                (when d
                  (set! dirname (directory-file-name d))))
              (set! n (- n 1))
              (set! extra-string
                    (cons (if (= 0 (%length file)) ; nil or "".
                              (let ((remote (file-remote-p dirname)))
                                (set! dirname #f) ; Could be `dirname' iso "".
                                (or remote ""))
                              file)
                          extra-string))
              (loop))))
        (when (= 0 n)
          (if (and dirname extra-string
                   (equal? dirname (file-name-directory dirname)))
              ;; We're just before the root.  Let's add the leading /
              ;; already.
              (set! extra-string (cons "" extra-string)))
          (set! uniquify-possibly-resolvable #t))
        (cond
         ((null? extra-string) base)
         ((string=? base "") ; Happens for dired buffers on the root directory.
          (mapconcat (lambda (x) x) extra-string "/"))
         ((eq? (uniquify-buffer-name-style) 'reverse)
          (mapconcat (lambda (x) x)
                     (cons base (reverse extra-string))
                     (or (uniquify-separator) "\\")))
         ((eq? (uniquify-buffer-name-style) 'forward)
          (mapconcat (lambda (x) x) (append extra-string (list base)) "/"))
         ((eq? (uniquify-buffer-name-style) 'post-forward)
          (concat base (or (uniquify-separator) "|")
                  (mapconcat (lambda (x) x) extra-string "/")))
         ((eq? (uniquify-buffer-name-style) 'post-forward-angle-brackets)
          (concat base "<" (mapconcat (lambda (x) x) extra-string "/") ">"))
         ((procedure? (uniquify-buffer-name-style))
          ((uniquify-buffer-name-style) base extra-string))
         (else (error "Bad value for uniquify-buffer-name-style: ~a"
                      (uniquify-buffer-name-style))))))

    ;; Deal with conflicting-sublist, all of whose elements have
    ;; identical "base" components.
    (define (uniquify-rationalize-conflicting-sublist conf-list old-name depth
                                                      rename-buffer-fn get-buffer-fn)
      ;; GNU Emacs's `uniquify-rationalize-conflicting-sublist'
      ;; (`uniquify.el:488').
      (when (pair? conf-list)
        (if (or (pair? (cdr conf-list))
                ;; Check that the proposed name doesn't conflict with
                ;; some existing buffer.
                (let ((buf (get-buffer-fn old-name)))
                  (and buf (not (eq? buf (uniquify-item-buffer (car conf-list)))))))
            (when uniquify-possibly-resolvable
              (set! uniquify-possibly-resolvable #f)
              (set! depth (+ depth 1))
              (for-each (lambda (item)
                          (set!uniquify-item-proposed
                           item
                           (uniquify-get-proposed-name
                            (uniquify-item-base item)
                            (uniquify-item-dirname item)
                            depth)))
                        conf-list)
              (uniquify-rationalize-a-list conf-list depth
                                           rename-buffer-fn get-buffer-fn))
            ;; The rename is this `if`'s ELSE arm in Emacs: a conflicting
            ;; sublist is only ever escalated, never renamed.
            (unless (string=? old-name "")
              (rename-buffer-fn (car conf-list) old-name)))))

    (define (uniquify-rename-buffer item newname)
      ;; GNU Emacs's `uniquify-rename-buffer' (`uniquify.el:508').
      (let ((buffer (uniquify-item-buffer item)))
        (unless (equal? newname (buffer-name buffer))
          (with-current-buffer buffer
            (parameterize ((uniquify-buffer-name-style #f)) ; Avoid hooks.
              ;; Pass the `unique' arg, so the advice doesn't mark it
              ;; as unmanaged.
              (rename-buffer newname #t))))))

    (define (uniquify--stateless-curname . args)
      ;; GNU Emacs's `uniquify--stateless-curname' (`uniquify.el:516'),
      ;; a `defvar-local'.
      (buffer-local-value (if (pair? args) (car args) (current-buffer))
                          'uniquify--stateless-curname #f))

    (define (set!uniquify--stateless-curname buffer value)
      (set-buffer-local-value! buffer 'uniquify--stateless-curname value))

    (define (uniquify-get-unique-names buffers)
      ;; GNU Emacs's `uniquify-get-unique-names' (`uniquify.el:519').
      (let ((buffer-names (make-hash-table ':size (%length buffers)
                                           ':test 'equal))
            (fix-lists-by-base '()))
        (for-each
         (lambda (buf)
           (with-current-buffer buf
             (set!uniquify--stateless-curname (current-buffer)
                                              (buffer-name buf))
             (puthash (buffer-name buf) buf buffer-names)
             (let ((items (uniquify-managed)))
               (when (pair? items)
                 (let* ((base (uniquify-item-base (car items)))
                        (entry (assoc base fix-lists-by-base)))
                   (if entry
                       (set-cdr! entry
                                 (cons (uniquify-make-item
                                        base (uniquify-buffer-file-name buf)
                                        buf #f)
                                       (cdr entry)))
                       (set! fix-lists-by-base
                             (cons (cons base
                                         (list (uniquify-make-item
                                                base (uniquify-buffer-file-name buf)
                                                buf #f)))
                                   fix-lists-by-base))))))))
         buffers)
        (for-each
         (lambda (pair)
           (uniquify-rationalize--generic
            (cdr pair)
            (lambda (item name)         ; rename-buffer
              (with-current-buffer (uniquify-item-buffer item)
                (remhash (uniquify--stateless-curname) buffer-names)
                (set!uniquify--stateless-curname (current-buffer) name)
                (puthash name (current-buffer) buffer-names)))
            (lambda (name)              ; get-buffer
              (gethash name buffer-names #f))))
         fix-lists-by-base)
        (map (lambda (buf)
               (with-current-buffer buf
                 (let ((name (uniquify--stateless-curname)))
                   (when name
                     (when (eq? name (buffer-name buf))
                       (set! name (copy-sequence name)))
                     (put-text-property 0 1 'uniquify-orig-buffer buf name))
                   (kill-local-variable 'uniquify--stateless-curname)
                   name)))
             buffers)))

    ;;----------------------------------------------------------------
    ;; Hooks from the rest of Emacs
    ;;----------------------------------------------------------------

    (define (uniquify-maybe-rerationalize-w/o-cb)
      ;; GNU Emacs's `uniquify-maybe-rerationalize-w/o-cb'
      ;; (`uniquify.el:564').
      (let ((managed (uniquify-managed)))
        (and (pair? managed)
             (cdr managed)
             (uniquify-buffer-name-style)
             (uniquify-rerationalize-w/o-cb managed))))

    (define (uniquify-kill-buffer-function)
      ;; GNU Emacs's `uniquify-kill-buffer-function' (`uniquify.el:575').
      (and (uniquify-after-kill-buffer-flag)
           (uniquify-maybe-rerationalize-w/o-cb)))

    (add-hook *kill-buffer-hook* uniquify-kill-buffer-function)

    (define (uniquify--rename-buffer-advice newname . args)
      ;; GNU Emacs's `uniquify--rename-buffer-advice'
      ;; (`uniquify.el:602'): "Uniquify buffer names with parts of
      ;; directory name."  Called directly from `Frename_buffer`
      ;; (`buffer.c:1742`) there; through the seam below here.
      (let ((unique (if (pair? args) (car args) #f)))
        (uniquify-maybe-rerationalize-w/o-cb)
        (if (or (not unique) (null? unique))
            ;; Mark this buffer so it won't be renamed by uniquify.
            (set!uniquify-managed (current-buffer) #f)
            (when (uniquify-buffer-name-style)
              ;; Rerationalize w.r.t the new name.
              (uniquify-rationalize-file-buffer-names
               newname
               (uniquify-buffer-file-name (current-buffer))
               (current-buffer))))))

    (define (uniquify--create-file-buffer-advice buf filename basename)
      ;; GNU Emacs's `uniquify--create-file-buffer-advice'
      ;; (`uniquify.el:618'): "Uniquify buffer names with parts of
      ;; directory name."  Called directly from `create-file-buffer'
      ;; (`files.el:2348').
      (when (uniquify-buffer-name-style)
        (uniquify-rationalize-file-buffer-names
         basename
         (file-name-directory (expand-file-name (directory-file-name filename)))
         buf)))

    (define (uniquify-unload-function)
      ;; GNU Emacs's `uniquify-unload-function' (`uniquify.el:627').
      (save-current-buffer
       (lambda ()
         (let ((buffers '()))
           (for-each (lambda (buf)
                       (set-buffer buf)
                       (when (pair? (uniquify-managed))
                         (set! buffers
                               (cons (cons buf
                                           (uniquify-item-base
                                            (car (uniquify-managed))))
                                     buffers))))
                     (buffer-list))
           (for-each (lambda (entry)
                       (set-buffer (car entry))
                       (rename-buffer (cdr entry) #t))
                     buffers))))
      ;; continue standard unloading
      #f)

    ;; The seam `rename-buffer' (buffer.scm) calls.
    (*uniquify--rename-buffer-advice-function* uniquify--rename-buffer-advice)

    ))
