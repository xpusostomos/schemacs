(define-library (schemacs sort)
  ;; GNU Emacs's `lisp/sort.el', ported whole: `sort-subr' and the
  ;; commands built on it - `sort-lines', `sort-paragraphs',
  ;; `sort-pages', `sort-fields', `sort-numeric-fields',
  ;; `sort-regexp-fields', `sort-columns', `reverse-region' and
  ;; `delete-duplicate-lines'.
  ;;
  ;; `reverse-region' is `editfns.scm`'s here (a placement: it needs
  ;; nothing this file has, and it was ported with `buffer-substring'
  ;; and `delete-region'); sort.el defines it, and this library does
  ;; not define a second one.
  ;;
  ;; **The only structural departure is `sort-reorder-buffer'`s
  ;; `min`/`max` locals**, renamed `min-pos`/`max-pos`: a Scheme `let`
  ;; of a procedure's name shadows the procedure (Lisp-1), and the
  ;; function calls `delete-region`, not `min`.
  ;;
  ;; `enable-multibyte-characters`/`set-buffer-multibyte` are not
  ;; carried (`no unibyte strings or buffers`, AGENTS.md), so the
  ;; temporary buffer is multibyte like every buffer here.

  (import
    (scheme base)
    (scheme case-lambda)
    (only (guile) catch throw caddr)
    (only (schemacs command)
          define-command current-prefix-arg)
    (only (schemacs custom)
          define-custom)
    (only (schemacs fns)
          sort nth nreverse plist-get string<
          make-hash-table gethash puthash)
    (only (schemacs data)
          string-to-number)
    (only (schemacs core lisp)
          forward-sexp)
    (only (schemacs subr)
          user-error make-syntax-table with-temp-buffer)
    (only (schemacs core syntax-macros)
          cond-e when-e unless-e push while-e)
    (only (schemacs editfns)
          save-excursion save-restriction
          point point-min point-max goto-char point-marker
          buffer-substring buffer-substring-no-properties
          delete-region insert insert-buffer-substring
          line-beginning-position line-end-position
          bolp eolp bobp eobp forward-line
          compare-buffer-substrings
          narrow-to-region region-beginning region-end
          message format
          *inhibit-field-text-motion*)
    (only (schemacs cmds)
          end-of-line beginning-of-line forward-char)
    (only (schemacs indentc)
          move-to-column current-column)
    (only (schemacs syntax)
          modify-syntax-entry set-syntax-table
          syntax-table skip-chars-forward skip-chars-backward)
    (only (schemacs search)
          looking-at re-search-forward search-backward
          match-beginning match-end string-match)
    (only (schemacs buffer)
          barf-if-buffer-read-only current-buffer set-buffer
          *case-fold-search*)
    (only (schemacs marker)
          copy-marker set-marker markerp marker-position)
    (only (schemacs textprop)
          text-properties-at next-property-change)
    (only (schemacs textmodes paragraphs)
          forward-paragraph paragraph-separate)
    (only (schemacs textmodes fill)
          with-buffer-unmodified-if-unchanged)
    (only (schemacs pages)
          forward-page)
    (only (schemacs help)
          substitute-command-keys)
    (only (schemacs callproc)
          call-process-region)
    (only (schemacs startup)
          system-type)
    (only (schemacs fileio)
          car-less-than-car))

  (export
   *sort-fold-case* *sort-numeric-base* sort-fields-syntax-table
   sort-columns-subprocess
   sort-subr sort-build-lists sort-reorder-buffer
   sort-lines sort-paragraphs sort-pages
   sort-fields sort-numeric-fields sort-fields-1 sort-skip-fields
   sort-regexp-fields sort-regexp-fields-next-record
   sort-columns delete-duplicate-lines)

  (begin

    (define (%pos x) (if (markerp x) (marker-position x) x))

    (define *sort-regexp-fields-regexp* (make-parameter #f))
    (define *sort-regexp-record-end* (make-parameter #f))

    (define-custom *sort-fold-case* #f
      "Non-nil if the buffer sort functions should ignore case."
      :type 'boolean
      :group 'sort)

    (define (sort-subr reverse? nextrecfun endrecfun . rest)
      "General text sorting routine to divide buffer into records and sort them.

We divide the accessible portion of the buffer into disjoint pieces
called sort records.  A portion of each sort record (perhaps all of
it) is designated as the sort key.  The records are rearranged in the
buffer in order by their sort keys.  The records may or may not be
contiguous.

Usually the records are rearranged in order of ascending sort key.
If REVERSE is non-nil, they are rearranged in order of descending sort key.
The variable `sort-fold-case' determines whether alphabetic case affects
the sort order."
      (let ((startkeyfun (and (pair? rest) (car rest)))
            (endkeyfun (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
            (predicate (and (pair? rest) (pair? (cdr rest))
                            (pair? (cddr rest)) (caddr rest)))
            (messages (> (- (point-max) (point-min)) 50000)))
        (save-excursion
          (when messages (message "Finding sort keys..."))
          (let* ((sort-lists (sort-build-lists nextrecfun endrecfun
                                               startkeyfun endkeyfun))
                 (old (reverse sort-lists)))
            (parameterize ((*case-fold-search* (*sort-fold-case*)))
            (unless (null? sort-lists)
              (unless reverse? (set! sort-lists (nreverse sort-lists)))
              (when messages (message "Sorting records..."))
              (set! sort-lists
                    (sort sort-lists
                          (cond
                           (predicate
                            (lambda (a b) (predicate (car a) (car b))))
                           ((number? (car (car sort-lists)))
                            car-less-than-car)
                           ((pair? (car (car sort-lists)))
                            (lambda (a b)
                              (> 0 (compare-buffer-substrings
                                    #f (car (car a)) (cdr (car a))
                                    #f (car (car b)) (cdr (car b))))))
                           (else
                            (lambda (a b) (string< (car a) (car b)))))))
              (when reverse? (set! sort-lists (nreverse sort-lists)))
              (when messages (message "Reordering buffer..."))
              (with-buffer-unmodified-if-unchanged
               (sort-reorder-buffer sort-lists old))))
            (when messages (message "Reordering buffer... Done"))))
        #f))

    (define (sort-build-lists nextrecfun endrecfun startkeyfun endkeyfun)
      ;; Parse buffer into records using the arguments as procedures;
      ;; return a list of records.  Each record looks like
      ;; (KEY STARTPOS . ENDPOS) where KEY is the sort key (a number or
      ;; string), and STARTPOS and ENDPOS are the bounds of this record
      ;; in the buffer. The records appear in the list lastmost first.
      ;;--------------------------------------------------------------
      (let ((sort-lists '())
            (start-rec #f)
            (done #f)
            (key #f))
        (while-e (not (eobp))
          (set! start-rec (point))
          (set! done #f)
          ;; Get key value, or move to start of key. `(catch 'key ...)'
          ;; is Emacs's `throw`, with the thrown value as its answer.
          (set! key
                (call/cc
                 (lambda (escape)
                   (catch 'key
                     (lambda ()
                       (or (and startkeyfun (startkeyfun))
                           (let ((start (point)))
                             (let ((endf (or endkeyfun
                                             (begin (set! done #t) endrecfun))))
                               (endf))
                             (cons start (point)))))
                     (lambda (k . vals)
                       (escape (and (pair? vals) (car vals))))))))
          ;; Move to end of this record (start of next one, or end of
          ;; buffer).
          (cond
           (done (set! done #f))
           (endrecfun (endrecfun))
           (nextrecfun (nextrecfun) (set! done #t)))
          (when key
            (push
             ;; consing optimization in case in which key is same as
             ;; record.
             (if (and (pair? key)
                      (equal? (car key) start-rec)
                      (equal? (cdr key) (point)))
                 (cons key key)
                 (cons key (cons start-rec (point))))
             sort-lists))
          (when (and (not done) nextrecfun) (nextrecfun)))
        sort-lists))

    (define (sort-reorder-buffer sort-lists old)
      (let ((last (point-min))
            (min-pos (point-min)) (max-pos (point-max))
            (old-buffer (current-buffer))
            (temp-buffer #f))
        (with-temp-buffer
          (set! temp-buffer (current-buffer))
          ;; Copy the sorted text into the temporary buffer.
          (while-e (pair? sort-lists)
            (goto-char (point-max))
            (insert-buffer-substring old-buffer
                                     last
                                     (nth 1 (car old)))
            (goto-char (point-max))
            (insert-buffer-substring old-buffer
                                     (nth 1 (car sort-lists))
                                     (cdr (cdr (car sort-lists))))
            (set! last (cdr (cdr (car old))))
            (set! sort-lists (cdr sort-lists))
            (set! old (cdr old)))
          (goto-char (point-max))
          (insert-buffer-substring old-buffer last max-pos)
          ;; Copy the reordered text from the temporary buffer to the
          ;; buffer we sorted (OLD-BUFFER).
          (set-buffer old-buffer)
          (let ((*inhibit-quit* #t))
            ;; Make sure insertions done for reordering save any
            ;; markers at the end of the sorted region, by leaving the
            ;; last character of the region.
            (delete-region min-pos (- max-pos 1))
            ;; Now replace the one remaining old character with the
            ;; sorted text.
            (goto-char (point-min))
            (insert-buffer-substring temp-buffer)
            (delete-region max-pos (+ max-pos 1))))))

    (define-command (sort-lines reverse beg end)
      "Sort lines in region alphabetically; REVERSE non-nil means descending order.
Interactively, REVERSE is the prefix argument, and BEG and END are the region.
Called from a program, there are three arguments:
REVERSE (non-nil means reverse order), BEG and END (region to sort).
The variable `sort-fold-case' determines whether alphabetic case affects
the sort order."
      (interactive "P\nr")
      (save-excursion
        (save-restriction
          (narrow-to-region beg end)
          (goto-char (point-min))
          ;; To make `end-of-line' and etc. to ignore fields.
          (parameterize ((*inhibit-field-text-motion* #t))
            (sort-subr reverse forward-line end-of-line)))))

    (define-command (sort-paragraphs reverse beg end)
      "Sort paragraphs in region alphabetically; argument means descending order.
Called from a program, there are three arguments:
REVERSE (non-nil means reverse order), BEG and END (region to sort).
The variable `sort-fold-case' determines whether alphabetic case affects
the sort order."
      (interactive "P\nr")
      (save-excursion
        (save-restriction
          (narrow-to-region beg end)
          (goto-char (point-min))
          (sort-subr reverse
                     (lambda ()
                       (while-e (and (not (eobp))
                                   (looking-at (paragraph-separate)))
                         (forward-line 1)))
                     (lambda ()
                       (forward-paragraph)
                       ;; If the buffer doesn't end with a newline, add
                       ;; a newline to avoid having paragraphs being
                       ;; concatenated after sorting.
                       (when (and (eobp) (not (bolp)))
                         (insert "\n")))))))

    (define-command (sort-pages reverse beg end)
      "Sort pages in region alphabetically; argument means descending order.
Called from a program, there are three arguments:
REVERSE (non-nil means reverse order), BEG and END (region to sort).
The variable `sort-fold-case' determines whether alphabetic case affects
the sort order."
      (interactive "P\nr")
      (save-excursion
        (save-restriction
          (narrow-to-region beg end)
          (goto-char (point-min))
          (sort-subr reverse
                     (lambda () (skip-chars-forward "\n"))
                     forward-page))))

    (define sort-fields-syntax-table
      (let ((table (make-syntax-table)))
        (let loop ((i 0))
          (when (< i 256)
            (modify-syntax-entry i "w" table)
            (loop (+ i 1))))
        (modify-syntax-entry #\space " " table)
        (modify-syntax-entry #\tab " " table)
        (modify-syntax-entry #\newline " " table)
        ;; for floating pt. numbers. -wsr
        (modify-syntax-entry #\. "_" table)
        table))

    (define-custom *sort-numeric-base* 10
      "The default base used by `sort-numeric-fields'."
      :type 'integer
      :group 'sort)

    (define-command (sort-numeric-fields field beg end)
      "Sort lines in region numerically by the ARGth field of each line.
Fields are separated by whitespace and numbered from 1 up.
Specified field must contain a number in each line of the region,
which may begin with \"0x\" or \"0\" for hexadecimal and octal values.
Otherwise, the number is interpreted according to sort-numeric-base.
With a negative arg, sorts by the ARGth field counted from the right.
Called from a program, there are three arguments:
FIELD, BEG and END.  BEG and END specify region to sort."
      (interactive "p\nr")
      (parameterize ((*inhibit-field-text-motion* #t))
        (sort-fields-1
         field beg end
         (lambda ()
           ;; Don't try to parse blank lines (they'll be sorted at the
           ;; start).
           (if (looking-at "[\t ]*$")
               0
               (begin
                 (sort-skip-fields field)
                 (let* ((base
                       (if (looking-at "\\(0x\\)[0-9a-f]\\|\\(0\\)[0-7]")
                           (cond ((match-beginning 1)
                                  (goto-char (match-end 1))
                                  16)
                                 ((match-beginning 2)
                                  (goto-char (match-end 2))
                                  8)
                                 (else #f))
                           #f)))
                 (string-to-number
                  (buffer-substring (point)
                                    (save-excursion
                                      (forward-sexp 1)
                                      (point)))
                  (or base (*sort-numeric-base*)))))))
         #f)))

    (define-command (sort-fields field beg end)
      "Sort lines in region lexicographically by the ARGth field of each line.
Fields are separated by whitespace and numbered from 1 up.
With a negative arg, sorts by the ARGth field counted from the right.
Called from a program, there are three arguments:
FIELD, BEG and END.  BEG and END specify region to sort.
The variable `sort-fold-case' determines whether alphabetic case affects
the sort order."
      (interactive "p\nr")
      (parameterize ((*inhibit-field-text-motion* #t))
        (sort-fields-1 field beg end
                       (lambda ()
                         (sort-skip-fields field)
                         #f)
                       (lambda () (skip-chars-forward "^ \t\n")))))

    (define (sort-fields-1 field beg end startkeyfun endkeyfun)
      (let ((tbl (syntax-table)))
        (when (= field 0) (set! field 1))
        (dynamic-wind
          (lambda () #f)
          (lambda ()
            (save-excursion
              (save-restriction
                (narrow-to-region beg end)
                (goto-char (point-min))
                (set-syntax-table sort-fields-syntax-table)
                (sort-subr #f forward-line end-of-line
                           startkeyfun endkeyfun))))
          (lambda () (set-syntax-table tbl)))))

    ;; Position at the beginning of field N on the current line,
    ;; assuming point is initially at the beginning of the line.
    (define (sort-skip-fields n)
      (if (> n 0)
          ;; Skip across N - 1 fields.
          (let ((i (- n 1)))
            (while-e (> i 0)
              (skip-chars-forward " \t")
              (skip-chars-forward "^ \t\n")
              (set! i (- i 1)))
            (skip-chars-forward " \t")
            (when (eolp)
              (error "Line has too few fields: ~a"
                     (buffer-substring (line-beginning-position)
                                       (line-end-position)))))
          (begin
            (end-of-line)
          ;; Skip back across - N - 1 fields.
          (let ((i (- (- n) 1)))
            (while-e (> i 0)
              (skip-chars-backward " \t")
              (skip-chars-backward "^ \t\n")
              (set! i (- i 1)))
            (skip-chars-backward " \t"))
          (when (bolp)
            (error "Line has too few fields: ~a"
                   (buffer-substring (line-beginning-position)
                                     (line-end-position))))
          ;; Position at the front of the field even if moving
          ;; backwards.
            (skip-chars-backward "^ \t\n"))))

    ;; Move to the beginning of the next match for record-regexp, and
    ;; set sort-regexp-record-end to the end of that match.  If the next
    ;; match is empty and does not advance point, skip one character and
    ;; try again.
    (define (sort-regexp-fields-next-record)
      (let ((oldpos (point)))
        (and (re-search-forward (*sort-regexp-fields-regexp*) #f 'move)
             (begin
               (*sort-regexp-record-end* (match-end 0))
               (if (= (*sort-regexp-record-end*) oldpos)
                   (begin
                     (forward-char 1)
                     (re-search-forward (*sort-regexp-fields-regexp*) #f 'move)
                     (*sort-regexp-record-end* (match-end 0)))
                   #t))
             (goto-char (match-beginning 0)))))

    (define-command (sort-regexp-fields reverse record-regexp key-regexp beg end)
      "Sort the text in the region lexicographically.
If called interactively, prompt for two regular expressions,
RECORD-REGEXP and KEY-REGEXP.

RECORD-REGEXP specifies the textual units to be sorted.
  For example, to sort lines, RECORD-REGEXP would be \"^.*$\".

KEY-REGEXP specifies the part of each record (i.e. each match for
  RECORD-REGEXP) to be used for sorting.
  If it is \"\\\\digit\", use the digit'th \"\\\\(...\\\\)\"
  match field specified by RECORD-REGEXP.
  If it is \"\\\\&\", use the whole record.
  Otherwise, KEY-REGEXP should be a regular expression with which
  to search within the record.  If a match for KEY-REGEXP is not
  found within a record, that record is ignored.

With a negative prefix arg, sort in reverse order.

The variable `sort-fold-case' determines whether alphabetic case affects
the sort order."
      (interactive "P\nsRegexp specifying records to sort: \nsRegexp specifying key within record: \nr")
      (cond
       ((or (equal? key-regexp "") (equal? key-regexp "\\&"))
        (set! key-regexp 0))
       ((string-match "\\`\\\\[1-9]\\'" key-regexp)
        (set! key-regexp (- (char->integer (string-ref key-regexp 1))
                            (char->integer #\0)))))
      (save-excursion
        (save-restriction
          (narrow-to-region beg end)
          (goto-char (point-min))
          (parameterize ((*sort-regexp-record-end* #f)
                         (*sort-regexp-fields-regexp* record-regexp))
            (re-search-forward (*sort-regexp-fields-regexp*) #f #t)
            (*sort-regexp-record-end* (point))
            (goto-char (match-beginning 0))
            (sort-subr reverse
                       sort-regexp-fields-next-record
                       (lambda ()
                         (goto-char (*sort-regexp-record-end*)))
                       (lambda ()
                         (call/cc
                          (lambda (escape)
                            (let ((n 0))
                              (cond ((number? key-regexp)
                                     (set! n key-regexp))
                                    ((re-search-forward key-regexp
                                                        (*sort-regexp-record-end*) #t)
                                     (set! n 0))
                                    (else (escape #f)))
                              (guard (e (else (escape #f)))
                                ;; if there was no such register
                                (cons (match-beginning n)
                                      (match-end n))))))))))))

    (define sort-columns-subprocess #t)

    (define-command (sort-columns reverse . rest)
      "Sort lines in region alphabetically by a certain range of columns.
For the purpose of this command, the region BEG...END includes
the entire line that point is in and the entire line the mark is in.
The column positions of point and mark bound the range of columns to sort on.
A prefix argument means sort into REVERSE order.
The variable `sort-fold-case' determines whether alphabetic case affects
the sort order.

Note that `sort-columns' rejects text that contains tabs,
because tabs could be split across the specified columns
and it doesn't know how to handle that.  Also, when possible,
it uses the `sort' utility program, which doesn't understand tabs.
Use \\[untabify] to convert tabs to spaces before sorting."
      (interactive "P\nr")
      (save-excursion
        ;; To make `end-of-line' and etc. to ignore fields.
        (parameterize ((*inhibit-field-text-motion* #t))
          (let ((beg (and (pair? rest) (car rest)))
                (end (and (pair? rest) (pair? (cdr rest)) (cadr rest)))
                (beg1 #f) (end1 #f) (col-beg1 #f) (col-end1 #f))
            (goto-char (min beg end))
            (set! col-beg1 (current-column))
            (beginning-of-line)
            (set! beg1 (point))
            (goto-char (max beg end))
            (set! col-end1 (current-column))
            (forward-line)
            (set! end1 (point))
            (let ((col-start (min col-beg1 col-end1))
                  (col-end (max col-beg1 col-end1)))
              (when (search-backward "\t" beg1 #t)
                (error "~a"
                       (substitute-command-keys
                        "sort-columns does not work with tabs -- use \\[untabify]")))
              (if (not (or (memq system-type '(windows-nt))
                           (let ((pos beg1) (fontified #f))
                             (catch 'found
                               (lambda ()
                                 (while-e (< pos end1)
                                   (let ((plist (text-properties-at pos)))
                                     (set! fontified (plist-get plist 'fontified))
                                     (while-e (pair? plist)
                                       (unless (or (eq? (car plist) 'fontified)
                                                   (and (eq? (car plist) 'face)
                                                        fontified))
                                         (throw 'found #t))
                                       (set! plist (cddr plist))))
                                   (set! pos (next-property-change pos #f end1))))
                                 #f)
                               (lambda (k . vals) (and (pair? vals) (car vals))))))
                  ;; Use the sort utility if we can; it is 4 times as
                  ;; fast. Do not use it if there are any non-font-lock
                  ;; properties in the region, since the sort utility
                  ;; would lose the properties. Tabs are used as field
                  ;; separator; on NetBSD, sort complains if "\n" is
                  ;; used as field separator.
                  (let ((sort-args (list (if reverse "-rt\t" "-t\t")
                                         (format #f "-k1.~a,1.~a"
                                                 (+ col-start 1)
                                                 (+ col-end 1)))))
                    (when (*sort-fold-case*)
                      (push "-f" sort-args))
                    (apply call-process-region beg1 end1 "sort" #t #t #f
                           sort-args))
                  ;; On ms-windows, use Emacs's own facilities.
                  (save-excursion
                    (save-restriction
                      (narrow-to-region beg1 end1)
                      (goto-char beg1)
                      (sort-subr reverse forward-line end-of-line
                                 (lambda () (move-to-column col-start) #f)
                                 (lambda () (move-to-column col-end) #f))))))))))

    (define-command (delete-duplicate-lines beg end reverse adjacent keep-blanks
                                            interactive)
      "Delete all but one copy of any identical lines in the region.
Non-interactively, arguments BEG and END delimit the region.
Normally it searches forwards, keeping the first instance of
each identical line.  If REVERSE is non-nil (interactively, with
a \\[universal-argument] prefix), it searches backwards and keeps the last instance of
each repeated line.

Identical lines need not be adjacent, unless the argument
ADJACENT is non-nil (interactively, with a \\[universal-argument] \\[universal-argument] prefix).
This is a more efficient mode of operation, and may be useful
on large regions that have already been sorted.

If the argument KEEP-BLANKS is non-nil (interactively, with a
\\[universal-argument] \\[universal-argument] \\[universal-argument] prefix), it retains repeated blank lines.

Returns the number of deleted lines.  Interactively, or if INTERACTIVE
is non-nil, it also prints a message describing the number of deletions."
      (interactive
       (progn
         (barf-if-buffer-read-only)
         (list (region-beginning) (region-end)
               (equal? (current-prefix-arg) '(4))
               (equal? (current-prefix-arg) '(16))
               (equal? (current-prefix-arg) '(64))
               #t)))
      (let ((lines (unless adjacent (make-hash-table ':test 'equal)))
            (line #f) (prev-line #f) (first-line #f)
            (count 0)
            (beg (copy-marker beg))
            (end (copy-marker end)))
        (save-excursion
          (goto-char (if reverse end beg))
          (when (and reverse (bolp)) (forward-char -1))
          (while-e (if reverse
                     (not first-line)
                     (and (< (point) (%pos end)) (not (eobp))))
            (set! first-line (and reverse (or (<= (point) (%pos beg)) (bobp))))
            (set! line (buffer-substring-no-properties
                        (line-beginning-position) (line-end-position)))
            (if (and keep-blanks (string=? "" line))
                (forward-line 1)
                (if (if adjacent (equal? line prev-line) (gethash line lines))
                    (begin
                      (delete-region (begin (forward-line 0) (point))
                                     (begin (forward-line 1) (point)))
                      (when reverse (forward-line -1))
                      (set! count (+ count 1)))
                    (begin
                      (if adjacent (set! prev-line line) (puthash line #t lines))
                      (forward-line (if reverse -1 1)))))))
        (set-marker beg #f)
        (set-marker end #f)
        (when interactive
          (message "Deleted ~a ~adduplicate line~a~a"
                   count
                   (if adjacent "adjacent " "")
                   (if (= count 1) "" "s")
                   (if reverse " backward" "")))
        count))
        ))
