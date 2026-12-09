(define-library (schemacs core tabulated-list)
  ;; This library mirrors GNU Emacs's `tabulated-list.el`: the mode for
  ;; displaying a list of entries in columns, which `buff-menu.el` is
  ;; written against. `list-buffers' does not format its own text - it
  ;; hands `tabulated-list-mode' a *format* (the columns, their widths and
  ;; their printers) and an *entries* function (the rows), and the mode
  ;; lays them out, sorts them, and redraws the buffer.
  ;;
  ;; This is a **subset**, and the subset is the part `(schemacs editor
  ;; buff-menu)' calls. Emacs's file is about nine hundred lines, most of
  ;; which is sorting through `tabulated-list-sort-key' and its comparators,
  ;; the header line (`tabulated-list-use-header-line' and the whole
  ;; `header-line-format' machinery this project does not have yet),
  ;; faces and text properties for the highlighting, padding by pixel
  ;; width rather than by column, and the `tabulated-list-get-entry' /
  ;; `tabulated-list-put-tag' editing API for modes that are also editors
  ;; of their own list. What is here is the format, the entries, laying
  ;; them out into the buffer, and refreshing.
  ;;
  ;; Where Emacs pads to the column width with `tabulated-list--col->px'
  ;; and pixel arithmetic, this pads in characters, which is what a
  ;; terminal has; that is the same simplification the renderer makes.
  ;;
  ;; See LAYOUT-PLAN.txt for the rule this library is a step of.

  (import
 (only (schemacs undo) text-editor-undo-disable! text-editor-undo-enable!)
    (scheme base)
    (scheme char)
    ;; `erase-buffer` is `buffer.c`'s and `with-current-buffer` is its
    ;; neighbour; the insertion is `editfns.c`'s `insert`.
    (only (schemacs buffer)
          *inhibit-read-only* erase-buffer with-current-buffer set-point
          buffer-beg buffer-pt buffer-z)
    (only (schemacs editfns)
          delete-region insert insert-and-inherit line-beginning-position
          line-end-position
          point propertize text-editor-cursor-line)
    ;; **The row carries its entry, and each column its name**, as text
    ;; properties - which is where `tabulated-list-get-id' and
    ;; `tabulated-list-set-col' read them from. That is Emacs's own
    ;; arrangement (`tabulated-list.el:574', `:633'), and it is what makes
    ;; a command that edits the list work on the text it is looking at.
    (only (schemacs textprop)
          get-text-property next-single-property-change put-text-property)
    ;; The buffer-local variables are the tree's accessor pairs: the slot
    ;; lives in the buffer, the parameter is the global default.
    (only (schemacs buffer)
          buffer-local-value bufferp current-buffer set-buffer-local-value!)
    (only (schemacs subr) run-hooks kbd)
    (only (schemacs fns) sort copy-sequence)
    (only (schemacs indentc) move-to-column)
    ;; The mode is `special-mode`'s child, as the C's is, and its keys
    ;; are `define-key`'d after the commands are defined.
    (only (schemacs core derived) define-derived-mode)
    (only (schemacs keymap) define-key make-sparse-keymap)
        (only (schemacs simple) special-mode special-mode-map
          next-line previous-line)
    (only (schemacs editfns)
          save-excursion goto-char point-min point-max eobp forward-line)
    (only (schemacs cmds) beginning-of-line forward-char)
    (only (schemacs search) re-search-forward)
    (only (schemacs character) string-width)
    (only (schemacs international mule-util) truncate-string-to-width)
    (only (schemacs indentc) current-column)
    (only (schemacs fns) string< make-hash-table gethash puthash
          copy-sequence)
    (only (schemacs symbol-props) put)
    (only (schemacs subr) user-error event-start posn-object posn-window
          posn-point)
    (only (schemacs keymap) set-keymap-parent)
    (only (guile) format list-set!)
    (only (schemacs buffer) set!buffer-truncate-lines)
    (only (schemacs frame) window-buffer)
    (only (schemacs textprop) previous-single-property-change)
    (only (schemacs editfns) point-max)
    (only (guile) while)
    )

  (export
   tabulated-list-entries
   tabulated-list-format
   tabulated-list-mode tabulated-list-mode-map
   tabulated-list-sort-button-map
   tabulated-list-get-id
   tabulated-list-get-entry
   tabulated-list-print
   tabulated-list-print-entry
   tabulated-list-revert
   tabulated-list-delete-entry
   tabulated-list-set-col
   tabulated-list-init-header
   tabulated-list-put-tag
   tabulated-list-clear-all-tags
   tabulated-list-sort tabulated-list-col-sort
   tabulated-list-widen-current-column
   tabulated-list-narrow-current-column
   tabulated-list-next-column tabulated-list-previous-column
   tabulated-list-format set!tabulated-list-format
   tabulated-list-entries set!tabulated-list-entries
   tabulated-list-padding set!tabulated-list-padding
   tabulated-list-use-header-line set!tabulated-list-use-header-line
   tabulated-list-printer set!tabulated-list-printer
   tabulated-list-revert-hook set!tabulated-list-revert-hook
   tabulated-list-sort-key set!tabulated-list-sort-key
   tabulated-list-groups set!tabulated-list-groups
   *tabulated-list-entries*
   *tabulated-list-format*
   )

  (begin

    (define *tabulated-list-format*
      ;; GNU Emacs's `tabulated-list-format': a vector of columns, each a
      ;; vector of (NAME WIDTH SORT-PREDICATE), where a width of 0 means
      ;; "as wide as the widest entry".
      ;;
      ;; It is a parameter here because it is a buffer-local variable in
      ;; Emacs - each list buffer has its own - and parameters are what
      ;; this project uses for that until buffer-local variables exist.
      ;;--------------------------------------------------------------
      (make-parameter '()))

    (define *tabulated-list-entries*
      ;; GNU Emacs's `tabulated-list-entries': either a list of (ID .
      ;; FIELDS) pairs, one per row, or a function of no arguments that
      ;; returns such a list. `LIST-BUFFERS--REFRESH' is a function, so
      ;; that the rows are made when the list is drawn rather than kept.
      ;;--------------------------------------------------------------
      (make-parameter '()))

    ;; **Buffer-local accessor pairs.** Emacs `defvar`s these with
    ;; `defvar-local`; here the buffer's slot is read first and the
    ;; parameter is the global default, so a mode's `setq-local` is a
    ;; `set!`-accessor and the parameter still serves the buffers (and
    ;; the old callers, like `buff-menu.scm`) that never set one.
    (define (tabulated-list-format)
      (buffer-local-value (current-buffer) 'tabulated-list-format
                          (*tabulated-list-format*)))
    (define (set!tabulated-list-format value)
      (set-buffer-local-value! (current-buffer) 'tabulated-list-format value))

    (define (tabulated-list-entries)
      (buffer-local-value (current-buffer) 'tabulated-list-entries
                          (*tabulated-list-entries*)))
    (define (set!tabulated-list-entries value)
      (set-buffer-local-value! (current-buffer) 'tabulated-list-entries value))

    (define (tabulated-list-padding)
      (buffer-local-value (current-buffer) 'tabulated-list-padding 0))
    (define (set!tabulated-list-padding value)
      (set-buffer-local-value! (current-buffer) 'tabulated-list-padding value))

    (define (tabulated-list-use-header-line)
      ;; Default nil: a header line would be the natural home for the
      ;; titles, and this tree has none (see the library header), so the
      ;; titles are the buffer's first line - the layout Emacs itself
      ;; uses with this variable nil.
      (buffer-local-value (current-buffer) 'tabulated-list-use-header-line #f))
    (define (set!tabulated-list-use-header-line value)
      (set-buffer-local-value! (current-buffer)
                               'tabulated-list-use-header-line value))

    (define (tabulated-list-printer)
      (buffer-local-value (current-buffer) 'tabulated-list-printer
                          tabulated-list-print-entry))
    (define (set!tabulated-list-printer value)
      (set-buffer-local-value! (current-buffer) 'tabulated-list-printer value))

    (define (tabulated-list-revert-hook)
      (buffer-local-value (current-buffer) 'tabulated-list-revert-hook '()))
    (define (set!tabulated-list-revert-hook value)
      (set-buffer-local-value! (current-buffer)
                               'tabulated-list-revert-hook value))

    (define (tabulated-list-sort-key)
      (buffer-local-value (current-buffer) 'tabulated-list-sort-key #f))
    (define (set!tabulated-list-sort-key value)
      (set-buffer-local-value! (current-buffer) 'tabulated-list-sort-key value))

    (define (tabulated-list-groups)
      (buffer-local-value (current-buffer) 'tabulated-list-groups #f))
    (define (set!tabulated-list-groups value)
      (set-buffer-local-value! (current-buffer) 'tabulated-list-groups value))

    (define tabulated-list--header-string #f)
    (define tabulated-list--original-order #f)

    (define (tabulated-list--entries)
      ;; The rows to draw, asking for them if they are a function: GNU
      ;; Emacs's `tabulated-list-entries' handles both forms the same way.
      ;;--------------------------------------------------------------
      (let ((entries (tabulated-list-entries)))
        (if (procedure? entries) (entries) entries)))

    (define (%tabulated-list-entry-cols entry)
      ;; An entry is Emacs's `(ID [DESC...])`; `buff-menu.scm` builds the
      ;; older dotted `(ID . DESCS)`. Both are read here.
      ;;--------------------------------------------------------------
      (let ((rest (cdr entry)))
        (if (and (pair? rest)
                 (null? (cdr rest))
                 (or (vector? (car rest)) (list? (car rest))))
            (car rest)
            rest)))

    (define (%tabulated-list-col-ref cols n)
      (if (vector? cols) (vector-ref cols n) (list-ref cols n)))

    (define (%tabulated-list-arg arg)
      ;; Emacs's optional POS with this library's older buffer argument:
      ;; a buffer means "that buffer's point", a number is POS, and no
      ;; argument is the current buffer's point.
      ;;--------------------------------------------------------------
      (let ((ed (if (bufferp arg) arg (current-buffer))))
        (values ed (cond ((not arg) (buffer-pt ed))
                         ((bufferp arg) (buffer-pt ed))
                         (else arg)))))

    (define (tabulated-list-get-id . rest)
      ;; GNU Emacs's `tabulated-list-get-id' (`tabulated-list.el:186'):
      ;; the ID of the entry on the line at POS, from the
      ;; `tabulated-list-id' property `tabulated-list-print-entry' left on
      ;; the row. Off an entry's line - the titles, or past the last row -
      ;; there is no property and the answer is #f.
      ;;--------------------------------------------------------------
      (call-with-values
          (lambda () (%tabulated-list-arg (and (pair? rest) (car rest))))
        (lambda (ed pos)
          (get-text-property pos 'tabulated-list-id ed))))

    (define (tabulated-list-get-entry . rest)
      ;; GNU Emacs's `tabulated-list-get-entry' (`:192'): the entry's
      ;; columns, from the `tabulated-list-entry' property, or #f off an
      ;; entry's line.
      ;;--------------------------------------------------------------
      (call-with-values
          (lambda () (%tabulated-list-arg (and (pair? rest) (car rest))))
        (lambda (ed pos)
          (get-text-property pos 'tabulated-list-entry ed))))

    (define (tabulated-list--col-prop column key default)
      ;; The value of KEY in COLUMN's property list - GNU Emacs's
      ;; `(plist-get (nthcdr 3 col) key)', the `:pad-right' and
      ;; `:right-align' a format entry may carry after its name, width and
      ;; sort predicate.
      ;;--------------------------------------------------------------
      ;;
      ;; `(nthcdr 3 col)' answers nil for a shorter column - buff-menu's
      ;; one-character annotation column is `("" 1)' - where `list-tail'
      ;; would raise; the properties simply start after the three
      ;; elements the column may not have.
      ;;--------------------------------------------------------------
      (let* ((column (if (vector? column) (vector->list column) column))
             (rest (let drop ((rest column) (n 3))
                     (if (or (zero? n) (null? rest))
                         rest
                         (drop (cdr rest) (- n 1))))))
        (let loop ((rest rest))
          (cond ((or (null? rest) (null? (cdr rest))) default)
                ((eq? (car rest) key) (cadr rest))
                (else (loop (cddr rest)))))))

    (define (tabulated-list--cell text want right-align)
      ;; TEXT in a column WANT characters wide: truncated when it is longer,
      ;; and padded on the left when RIGHT-ALIGN and on the right otherwise.
      ;;
      ;; **This is the arithmetic the titles and the rows share**, which the
      ;; C's own comment asks for - "FIXME: Should share code with
      ;; `tabulated-list-print-col'!" (`tabulated-list.el:288') - and the
      ;; reason its titles and its rows line up.
      ;;--------------------------------------------------------------
      (let* ((text (if (> (string-length text) want)
                       (substring text 0 want)
                       text))
             (pad (max 0 (- want (string-length text)))))
        (if right-align
            (string-append (make-string pad #\space) text)
            (string-append text (make-string pad #\space)))))

    (define (tabulated-list--widths entries)
      ;; The width of each column: the format's width, or - for a width of
      ;; 0 - the widest field in that column, which is Emacs's rule.
      ;;--------------------------------------------------------------
      (let ((format (tabulated-list-format)))
        (let ((format (if (vector? format) (vector->list format) format)))
          (let loop ((columns format) (at 0) (acc '()))
            (if (null? columns)
                (reverse acc)
                (let* ((column (car columns))
                       (declared (cadr column))
                       (width (if (= declared 0)
                                  (let loop ((rest entries) (widest 0))
                                    (if (null? rest)
                                        widest
                                        (let* ((fields (%tabulated-list-entry-cols (car rest)))
                                               (fields (if (vector? fields)
                                                           (vector->list fields)
                                                           fields))
                                               (field (list-ref fields at))
                                               (w (string-width
                                                  (if (string? field)
                                                      field
                                                    (car field)))))
                                          (loop (cdr rest)
                                                (max widest w)))))
                                  declared)))
                  (loop (cdr columns) (+ 1 at) (cons width acc))))))))

    (define (tabulated-list-print-col col-desc column width last?)
      ;; GNU Emacs's `tabulated-list-print-col' (`tabulated-list.el:598'):
      ;; insert one column at point and answer the character column after
      ;; it. The column's *name* is left on its text as the
      ;; `tabulated-list-column-name' property, which is how
      ;; `tabulated-list-set-col' finds the column again.
      ;;
      ;; The last column is not padded - trailing spaces on every line
      ;; would be noise, and Emacs leaves it unpadded too. Where the C
      ;; pads by pixel width (`tabulated-list--col->px') this pads in
      ;; characters, the same simplification the renderer makes.
      ;;--------------------------------------------------------------
      (let* ((beg (point))
             (pad-right (tabulated-list--col-prop column ':pad-right 1))
             (right-align (tabulated-list--col-prop column ':right-align #f)))
        (if last?
            (insert col-desc)
            (begin
              ;; `(max 1 ...)': a width of 0 is "as wide as the widest
              ;; entry", resolved by `tabulated-list--widths'; a *negative*
              ;; width is Emacs's older way of saying `:right-align'.
              (insert (tabulated-list--cell col-desc
                                            (max 1 (abs width))
                                            (or right-align (< width 0))))
              (when (>= pad-right 0)
                (insert (make-string pad-right #\space)))))
        (put-text-property beg (point) 'tabulated-list-column-name (car column))
        (+ 0 (abs width))))

    (define (tabulated-list--column-number name)
      (let ((format (tabulated-list-format)))
        (let loop ((rest (if (vector? format) (vector->list format) format))
                   (n 0))
          (cond ((null? rest) (error "No column named ~a" name))
                ((equal? (car (car rest)) name) n)
                (else (loop (cdr rest) (+ n 1)))))))

    (define (tabulated-list--get-sorter)
      ;; "Return a sorting predicate for the current tabulated-list."
      ;;--------------------------------------------------------------
      (let ((key (tabulated-list-sort-key)))
        (and key (car key)
             (let* ((n (tabulated-list--column-number (car key)))
                    (format (if (vector? (tabulated-list-format))
                                (vector->list (tabulated-list-format))
                                (tabulated-list-format)))
                    (sorter (let ((col (list-ref format n)))
                              (and (>= (length col) 3) (list-ref col 2))))
                    (sorter (if (eq? sorter #t)
                                (lambda (a b)
                                  (let ((x (%tabulated-list-col-ref
                                            (%tabulated-list-entry-cols a) n))
                                        (y (%tabulated-list-col-ref
                                            (%tabulated-list-entry-cols b) n)))
                                    (string< (if (string? x) x (car x))
                                             (if (string? y) y (car y)))))
                                sorter)))
               (if (cdr key)
                   (lambda (a b) (sorter b a))
                   sorter)))))

    (define (tabulated-list-init-header)
      "Set up header line for the Tabulated List buffer."
      ;; The titles are the buffer's first line here (no header line);
      ;; `tabulated-list-print` prints them from this string.
      ;;--------------------------------------------------------------
      (set! tabulated-list--header-string (tabulated-list--header)))

    (define (tabulated-list-put-tag tag . rest)
      "Put TAG in the padding area of the current line.
TAG should be a string, with length <= `tabulated-list-padding'.
If ADVANCE is non-nil, move forward by one line afterwards."
      (let ((advance (and (pair? rest) (car rest)))
            (padding (tabulated-list-padding)))
        (unless (string? tag)
          (error "Invalid argument to `tabulated-list-put-tag'"))
        (unless (> padding 0)
          (error "Unable to tag the current line"))
        (save-excursion
          (beginning-of-line)
          (when (tabulated-list-get-entry)
            (let ((beg (point)))
              (parameterize ((*inhibit-read-only* #t))
                (forward-char padding)
                ;; `insert-and-inherit', as the C does: the tag is
                ;; written inside the row's propertized run, so it must
                ;; come back with the row's `tabulated-list-id' - the
                ;; delete commands look the entry up at point after
                ;; looking for the tag.
                (insert-and-inherit
                 (let ((width (string-width tag)))
                          (if (<= width padding)
                              (string-append
                               tag (make-string (- padding width) #\space))
                              (truncate-string-to-width tag padding))))
                (delete-region beg (+ beg padding)))))
          (if advance (forward-line 1)))))

    (define (tabulated-list-clear-all-tags)
      "Clear all tags from the padding area in the current buffer."
      (let ((padding (tabulated-list-padding)))
        (unless (> padding 0)
          (error "There can be no tags in current buffer"))
        (save-excursion
          (goto-char (point-min))
          (parameterize ((*inhibit-read-only* #t))
            (let ((empty (make-string padding #\space)))
              (let loop ()
                (when (re-search-forward
                       (format #f "^ {0,~a}[^ ]" (- padding 1)) #f 'noerror)
                  (tabulated-list-put-tag empty)
                  (loop))))))))

    ;;----------------------------------------------------------------
    ;; Printing - `tabulated-list.el:562'-`:700'
    ;;----------------------------------------------------------------

    (define (tabulated-list-print . rest)
      ;; Draw the list into the current buffer, or the buffer named by the
      ;; old API's first argument: GNU Emacs's `tabulated-list-print'.
      ;; REMEMBER-POS moves point back to the entry it was on; this is the
      ;; `(tabulated-list-print t)` call every mode makes after sorting.
      ;;--------------------------------------------------------------
      (let* ((arg (and (pair? rest) (car rest)))
             (ed (if (bufferp arg) arg (current-buffer)))
             (remember (and arg (not (bufferp arg))))
             (entries (tabulated-list--entries))
             (entries (if (procedure? entries) (entries) entries))
             (sorter (tabulated-list--get-sorter))
             (entries (if sorter (sort (copy-sequence entries) sorter) entries))
             (entry-id #f)
             (saved-col 0))
        (with-current-buffer ed
          (when remember
            (set! entry-id (tabulated-list-get-id))
            (set! saved-col (current-column)))
          (let ((widths (tabulated-list--widths entries)))
            (text-editor-undo-disable! ed)
            (parameterize ((*inhibit-read-only* #t))
              (erase-buffer)
              (insert (or tabulated-list--header-string
                          (tabulated-list--header)))
              (insert "\n")
              (for-each
               (lambda (entry)
                 (let ((printer (tabulated-list-printer)))
                   (if (eq? printer tabulated-list-print-entry)
                       (tabulated-list-print-entry
                        (car entry) (%tabulated-list-entry-cols entry) widths)
                       (printer (car entry)
                                (%tabulated-list-entry-cols entry)))))
               entries))
            (text-editor-undo-enable! ed))
          ;; "If REMEMBER-POS was specified, move to the old location."
          (if (and remember entry-id)
              (begin
                (goto-char (buffer-beg ed))
                (forward-line 1)        ; the titles
                (let loop ()
                  (cond ((eobp) (goto-char (buffer-beg ed)))
                        ((equal? entry-id (tabulated-list-get-id))
                         (move-to-column saved-col))
                        (else (forward-line 1) (loop)))))
              (goto-char (buffer-beg ed)))
          entry-id)))

    (define (tabulated-list--header)
      ;; The column titles: GNU Emacs's `tabulated-list-init-header'
      ;; (`tabulated-list.el:287'), laid out with the same arithmetic as
      ;; the rows.  Alignment is in characters (a terminal has no
      ;; pixels), and the sort indicator is the tty's `^`/`v`.
      ;;--------------------------------------------------------------
      (let ((widths (tabulated-list--widths (tabulated-list--entries)))
            (sort-key (tabulated-list-sort-key)))
        (let loop ((columns (if (vector? (tabulated-list-format))
                                (vector->list (tabulated-list-format))
                                (tabulated-list-format)))
                   (widths widths)
                   (acc (make-string (max (tabulated-list-padding) 0)
                                     #\space)))
          (cond
           ((null? columns) (propertize acc 'face 'header-line))
           (else
            (let* ((column (car columns))
                   (width (car widths))
                   (last? (null? (cdr columns)))
                   (name (car column))
                   (sort (and (>= (length column) 3) (list-ref column 2)))
                   (pad-right (tabulated-list--col-prop column ':pad-right 1))
                   (right-align (tabulated-list--col-prop column ':right-align #f))
                   (label (cond
                           ((not sort) name)
                           ((and sort-key (equal? name (car sort-key)))
                            (string-append
                             name " "
                             (if (cdr sort-key) "^" "v")))
                           (else name))))
              (loop (cdr columns) (cdr widths)
                    (string-append
                     acc
                     (if last?
                         label
                         (string-append
                          (tabulated-list--cell label (max 1 (abs width))
                                                (or right-align (< width 0)))
                          (if (>= pad-right 0)
                              (make-string pad-right #\space)
                              "")))))))))))

    (define (tabulated-list-print-entry id cols widths)
      ;; GNU Emacs's `tabulated-list-print-entry': the row at point, with
      ;; the entry's ID and its columns left on the text as properties.
      ;;--------------------------------------------------------------
      (let ((beg (point))
            (format (tabulated-list-format))
            (padding (max (tabulated-list-padding) 0)))
        (parameterize ((*inhibit-read-only* #t))
          (when (> padding 0)
            (insert (make-string padding #\space)))
          (let loop ((fields (if (vector? cols) (vector->list cols) cols))
                     (columns (if (vector? format)
                                  (vector->list format) format))
                     (widths widths))
            (cond ((null? fields) #f)
                  (else
                   (tabulated-list-print-col (car fields) (car columns)
                                             (car widths) (null? (cdr fields)))
                   (loop (cdr fields) (cdr columns) (cdr widths)))))
          (insert "\n")
          (put-text-property beg (point) 'tabulated-list-id id)
          (put-text-property beg (point) 'tabulated-list-entry cols))))

    (define (tabulated-list-revert . rest)
      ;; GNU Emacs's `tabulated-list-revert', the mode's
      ;; `revert-buffer-function`: run the hook, then print.
      ;;--------------------------------------------------------------
      (run-hooks (tabulated-list-revert-hook))
      (tabulated-list-print #t))

    (define (tabulated-list-delete-entry ed)
      ;; GNU Emacs's `tabulated-list-delete-entry' (`tabulated-list.el:641'):
      ;; "Delete the Tabulated List entry at point. Return a list (ID
      ;; COLS) ... Move point to the beginning of the deleted entry.
      ;; Return nil if there is no entry at point."
      ;;
      ;; It changes the buffer and nothing else - the entry in
      ;; `tabulated-list-entries' that it came from is left alone, which
      ;; is what the docstring means by "does not alter
      ;; `tabulated-list-entries'".
      ;;--------------------------------------------------------------
      (let ((id (tabulated-list-get-id ed))
            (cols (tabulated-list-get-entry ed)))
        (when cols
          ;; `(inhibit-read-only t)' - the list buffer is read-only
          ;; (`special-mode' made it so), and the list is not the user's
          ;; text.
          (parameterize ((*inhibit-read-only* #t))
            (with-current-buffer ed
              (delete-region (line-beginning-position)
                             (+ 1 (line-end-position)))))
          (list id cols))))

    (define (tabulated-list-set-col ed col desc change-entry-data?)
      ;; GNU Emacs's `tabulated-list-set-col' (`tabulated-list.el:658'):
      ;; replace one column's text in the entry at point, finding the
      ;; column by the `tabulated-list-column-name' property that
      ;; `tabulated-list-print-col' left on it - the property is what says
      ;; where one column ends and the next begins.
      ;;
      ;; With CHANGE-ENTRY-DATA the entry's own field is changed too, as
      ;; the C's `(aset entry col desc)' does; the entry here is a *list*
      ;; of fields, not a vector, so it is `list-set!'.
      ;;
      ;; COL is a column *number*. Emacs also takes a column *name* and
      ;; resolves it through `tabulated-list--column-number'; nothing here
      ;; asks for that form, so it is not carried.
      ;;--------------------------------------------------------------
      (let* ((format (tabulated-list-format))
             (i col)
             (name (car (list-ref format i)))
             (entry (tabulated-list-get-entry ed)))
        (unless entry
          (error "No Tabulated List entry at position" (buffer-pt ed)))
        (with-current-buffer ed
          (let ((eol (line-end-position))
                (bol (line-beginning-position))
                ;; **The row's identity is taken before the edit and put
                ;; back after it.** `set-col' deletes the column's text and
                ;; inserts new text in its place, and in Emacs that text
                ;; inherits the row's `tabulated-list-id' and
                ;; `tabulated-list-entry' because a text property sticks
                ;; both ways by default. This tree's property layer does
                ;; not carry them across the delete, so without this the
                ;; row a command has just marked can no longer say which
                ;; buffer it is - `Buffer-menu-execute' then walks past its
                ;; own marks.
                (row-id (tabulated-list-get-id ed))
                (row-entry (tabulated-list-get-entry ed))
                (width (car (list-tail (tabulated-list--widths
                                        (tabulated-list--entries))
                                       i)))
                (last? (= i (- (length format) 1)))
                (prop 'tabulated-list-column-name))
            ;; The column's start: the line's beginning when that is
            ;; already the column, and otherwise the next position at
            ;; which the property becomes this column's name - the C's
            ;; `(unless (equal (get-text-property pos prop) name) (while
            ;; ...))'.
            (let ((pos (if (equal? (get-text-property bol prop ed) name)
                           bol
                           (let loop ((p bol))
                             (let ((next (next-single-property-change p prop ed eol)))
                               (if (and next (< next eol)
                                        (not (equal? (get-text-property next prop ed)
                                                     name)))
                                   (loop next)
                                   next))))))
              (if (or (not pos) (>= pos eol))
                  (error "Column does not exist" i)
                  ;; `(inhibit-read-only t)' here too - see
                  ;; `tabulated-list-delete-entry'.
                  (parameterize ((*inhibit-read-only* #t))
                    (let ((end (next-single-property-change pos prop ed eol))
                          (line-end eol))
                      (delete-region pos end)
                      (set-point ed pos)
                      (tabulated-list-print-col desc (list-ref format i) width last?)
                      (when change-entry-data?
                        (list-set! entry i desc))
                      (put-text-property bol line-end 'tabulated-list-id row-id)
                      (put-text-property bol line-end 'tabulated-list-entry
                                         row-entry)))))))))


        ;;----------------------------------------------------------------
    ;; The sort commands and the mode
    ;;----------------------------------------------------------------

    (define tabulated-list-sort-button-map (make-sparse-keymap))
    (define tabulated-list-mode-map (make-sparse-keymap))
    (define tabulated-list-mode-hook (make-parameter '()))

    (define (tabulated-list--sort-by-column-name name)
      (when name
        (unless tabulated-list--original-order
          ;; "Store the original order so that we can restore it later."
          (set! tabulated-list--original-order (make-hash-table ':test 'equal))
          (let ((entries (tabulated-list--entries)))
            (let ((entries (if (procedure? entries) (entries) entries)))
              (let loop ((rest entries) (i 0))
                (when (pair? rest)
                  (puthash (car rest) i tabulated-list--original-order)
                  (loop (cdr rest) (+ i 1)))))))
        ;; "Flip the sort order on a second click."
        (let ((key (tabulated-list-sort-key)))
          (if (and key (equal? name (car key)))
              (set-cdr! key (not (cdr key)))
              (set!tabulated-list-sort-key (cons name #f))))
        (tabulated-list-init-header)
        (tabulated-list-print #t)))

    (define (tabulated-list-col-sort . rest)
      "Sort Tabulated List entries by the column of the mouse click E."
      (let* ((e (and (pair? rest) (car rest)))
             (pos (event-start e))
             (obj (posn-object pos))
             (win (posn-window pos)))
        (with-current-buffer (window-buffer win)
          (tabulated-list--sort-by-column-name
           (get-text-property (if obj (cdr obj) (posn-point pos))
                              'tabulated-list-column-name)))))

    (define (tabulated-list-sort . rest)
      "Sort Tabulated List entries by the column at point.
With a numeric prefix argument N, sort the Nth column.

If the numeric prefix is -1, restore order the list was
originally displayed in."
      (let ((n (and (pair? rest) (car rest)))
            (format (tabulated-list-format)))
        (when (and n (or (>= n (length format)) (< n -1)))
          (user-error "Invalid column number"))
        (if (equal? n -1)
            (begin
              (unless tabulated-list--original-order
                (error "Order is already in original order"))
              (let ((table tabulated-list--original-order))
                (set!tabulated-list-entries
                 (sort (tabulated-list--entries)
                       (lambda (e1 e2)
                         (< (gethash e1 table) (gethash e2 table))))))
              (set!tabulated-list-sort-key #f)
              (tabulated-list-init-header)
              (tabulated-list-print #t))
            (let ((name (if n
                            (car (list-ref (if (vector? format)
                                               (vector->list format) format)
                                           n))
                            (get-text-property (point)
                                               'tabulated-list-column-name))))
              (if (and name
                       (let* ((fmt (if (vector? (tabulated-list-format))
                                       (vector->list (tabulated-list-format))
                                       (tabulated-list-format)))
                              (col (list-ref fmt
                                             (tabulated-list--column-number
                                              name))))
                         (and (>= (length col) 3) (list-ref col 2))))
                  (tabulated-list--sort-by-column-name name)
                  (user-error "Cannot sort by ~a" name))))))

    (define (tabulated-list-widen-current-column . rest)
      "Widen the current tabulated-list column by N chars."
      (let ((n (or (and (pair? rest) (car rest)) 1))
            (start (current-column))
            (entry (tabulated-list-get-entry))
            (format (tabulated-list-format))
            (col-nb 0)
            (total-width 0)
            (found #f))
        (let ((columns (if (vector? format) (vector->list format) format)))
          (while (and (not found) (< col-nb (length columns)))
            (let* ((column (list-ref columns col-nb))
                   (col-width (cadr column))
                   (desc (and entry (< col-nb (length entry))
                              (list-ref entry col-nb)))
                   (desc-width (if desc
                                   (string-width (if (string? desc) desc
                                                     (car desc)))
                                   0))
                   (pad (or (tabulated-list--col-prop column ':pad-right 1) 1)))
              (set! total-width (+ total-width (max col-width desc-width) pad))
              (cond
               ((>= start total-width) (set! col-nb (+ col-nb 1)))
               (else
                (set! found #t)
                ;; "copy it before mutating": the format may be shared.
                (let ((new-format (copy-sequence columns))
                      (new-col (copy-sequence (list-ref columns col-nb))))
                  (list-set! new-col 1 (max 1 (+ col-width n)))
                  (list-set! new-format col-nb new-col)
                  (set!tabulated-list-format (list->vector new-format))
                  (tabulated-list-print #t)
                  (tabulated-list-init-header)))))))))

    (define (tabulated-list-narrow-current-column . rest)
      "Narrow the current tabulated list column by N chars."
      (tabulated-list-widen-current-column
       (- (or (and (pair? rest) (car rest)) 1))))

    (define (tabulated-list-next-column . rest)
      "Go to the start of the next column after point on the current line."
      (let ((arg (or (and (pair? rest) (car rest)) 1)))
        (do ((i 0 (+ i 1))) ((>= i arg))
          (let ((next (or (next-single-property-change
                           (point) 'tabulated-list-column-name)
                          (point-max))))
            (when (<= next (line-end-position))
              (goto-char next))))))

    (define (tabulated-list-previous-column . rest)
      "Go to the start of the column point is in on the current line."
      (let ((arg (or (and (pair? rest) (car rest)) 1)))
        (do ((i 0 (+ i 1))) ((>= i arg))
          (let ((prev (or (previous-single-property-change
                           (point) 'tabulated-list-column-name)
                          1)))
            (unless (< prev (line-beginning-position))
              (goto-char prev))))))

    (define-derived-mode (tabulated-list-mode special-mode "Tabulated"
                          tabulated-list-mode-map tabulated-list-mode-hook)
      "Generic major mode for browsing a list of items.
This mode is usually not used directly; instead, other major
modes are derived from it, using `define-derived-mode'."
      (set!buffer-truncate-lines (current-buffer) #t)
      (text-editor-undo-disable! (current-buffer))
      (set-buffer-local-value! (current-buffer) 'revert-buffer-function
                               tabulated-list-revert)
      (set!tabulated-list-sort-key #f)
      (set! tabulated-list--original-order #f))

    (put 'tabulated-list-mode 'mode-class 'special)
    (set-keymap-parent tabulated-list-mode-map special-mode-map)

    ;; The keymaps' bindings, after the commands they name.
    (define-key tabulated-list-mode-map (kbd "n") next-line)
    (define-key tabulated-list-mode-map (kbd "p") previous-line)
    (define-key tabulated-list-mode-map (kbd "M-<left>")
                tabulated-list-previous-column)
    (define-key tabulated-list-mode-map (kbd "M-<right>")
                tabulated-list-next-column)
    (define-key tabulated-list-mode-map (kbd "S") tabulated-list-sort)
    (define-key tabulated-list-mode-map (kbd "}")
                tabulated-list-widen-current-column)
    (define-key tabulated-list-mode-map (kbd "{")
                tabulated-list-narrow-current-column)
    (define-key tabulated-list-sort-button-map (kbd "RET") tabulated-list-sort)
    (define-key tabulated-list-sort-button-map (kbd "<mouse-1>")
                tabulated-list-col-sort)
    (define-key tabulated-list-sort-button-map (kbd "<mouse-2>")
                tabulated-list-col-sort)

    ))
