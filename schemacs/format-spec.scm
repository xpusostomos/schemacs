(define-library (schemacs format-spec)
  ;; This library mirrors GNU Emacs's `lisp/format-spec.el': `format-spec'
  ;; and the flag/parsing helpers under it, and `format-spec-make'.
  ;;
  ;; **The procedure is `%emacs-format' and the parameter keeps the name
  ;; `FORMAT'.** Emacs is a Lisp-2, so `format-spec''s FORMAT parameter
  ;; does not hide the `format' it calls; a Scheme parameter would, so
  ;; the import is renamed here and the body calls `%emacs-format' -
  ;; `dired-aux''s `%gformat' precedent.
  ;;
  ;; **Departures, each named where it bites:**
  ;;
  ;;   * `(read-from-string trunc 1)' - the digits of the precision -
  ;;     is `string-to-number' of the part after the `.': the grammar
  ;;     admits only digits there, and the two agree on them.
  ;;     `read-from-string' (`lread.c') is not ported.
  ;;   * `(functionp res)' is `procedure?': a specification value is a
  ;;     procedure here, never a symbol (`eval.scm''s funcall rule).
  ;;   * `(assq char specification)' is `assv': Emacs's characters are
  ;;     fixnums and compare with `eq' by value; a character here is not
  ;;     a number, and `eqv?' is the test that compares two of them.
  ;;   * `(mapcan ...)' over the flag string is a walk. The flags total
  ;;     at most a few characters and only `memq' tests read the list,
  ;;     so the order it is built in does not matter.
  ;;
  ;; The `rx' pattern is Emacs's own: optional flags `[ 0<>^_-]+',
  ;; optional width digits, optional `.digits' precision, then the
  ;; alpha specification character. A trailing `%' therefore reaches the
  ;; "Invalid format string" arm, as in Emacs.
  (import
    (scheme base)
    (scheme char)
    ;; `%emacs-format' is Emacs's `format' (`editfns.c'), renamed so the
    ;; FORMAT parameter can keep Emacs's name; see the header.
    (rename (only (schemacs editfns)
                  format insert insert-and-inherit delete-region
                  following-char point point-min point-max
                  buffer-substring buffer-string string-to-char
                  goto-char)
            (format %emacs-format))
    (only (schemacs subr) with-temp-buffer)
    (only (schemacs buffer) current-buffer with-current-buffer)
    (only (schemacs search) search-forward looking-at match-end match-string)
    (only (schemacs cmds) delete-char)
    (only (schemacs character) string-width)
    (only (schemacs international mule-util) truncate-string-to-width)
    (only (schemacs casefiddle) upcase downcase)
    (only (schemacs fns) concat)
    (only (schemacs data) string-to-number)
    (only (schemacs core rx) rx))

  (export format-spec format-spec-make)

  (begin

    (define (format-spec format specification . rest)
      "Return a string based on FORMAT and SPECIFICATION.
FORMAT is a string containing `format'-like specs like \"su - %u %k\".
SPECIFICATION is an alist mapping format specification characters
to their substitutions.

Each %-spec may contain optional flag, width, and precision
specifiers, as follows:

  %<flags><width><precision>character

The following flags are allowed:

* 0: Pad to the width, if given, with zeros instead of spaces.
* -: Pad to the width, if given, on the right instead of the left.
* <: Truncate to the width and precision, if given, on the left.
* >: Truncate to the width and precision, if given, on the right.
* ^: Convert to upper case.
* _: Convert to lower case.

The width and precision specifiers behave like the corresponding
ones in `format' when applied to %s.

The substitution for a specification character can also be a
function, taking no arguments and returning a string to be used
for the replacement.  It will only be called if FORMAT uses that
character.

Any text properties of FORMAT are copied to the result, with any
text properties of a %-spec itself copied to its substitution.

IGNORE-MISSING indicates how to handle %-spec characters not
present in SPECIFICATION.  If it is nil or omitted, emit an
error; if it is the symbol `ignore', leave those %-specs verbatim
in the result, including their text properties, if any; if it is
the symbol `delete', remove those %-specs from the result;
otherwise do the same as for the symbol `ignore', but also leave
any occurrences of \"%%\" in FORMAT verbatim in the result.

If SPLIT, instead of returning a single string, a list of strings
is returned, where each format spec is its own element."
      ;; `format-spec.el:30'.
      ;;--------------------------------------------------------------
      (let ((ignore-missing (if (pair? rest) (car rest) #f))
            (split (if (and (pair? rest) (pair? (cdr rest))) (cadr rest) #f))
            (orig-buffer (current-buffer)))
        (with-temp-buffer
          (let ((split-start (point-min))
                (split-result '()))
            (insert format)
            (goto-char (point-min))
            (let loop ()
              (when (search-forward "%" #f #t)
                (let ((next (following-char)))
                  (cond
                   ;; Quoted percent sign.
                   ((and next (char=? next #\%))
                    (when (memq ignore-missing '(#f ignore delete))
                      (delete-char 1)))
                   ;; Valid format spec.
                   ((looking-at (rx (? (group (+ (in " 0<>^_-"))))
                                    (? (group (+ digit)))
                                    (? (group #\. (+ digit)))
                                    (group alpha)))
                    (let* ((beg (point))
                           (end (match-end 0))
                           (flags (match-string 1))
                           (width (match-string 2))
                           (trunc (match-string 3))
                           (spec-char (string-ref (match-string 4) 0))
                           (cell (if (pair? specification)
                                     (assv spec-char specification)
                                     #f))
                           (res (if cell (cdr cell) #f))
                           (text (if (procedure? res)
                                     ;; Emacs always has a current
                                     ;; buffer; this tree's is #f when a
                                     ;; script calls before any buffer
                                     ;; is current, and then there is
                                     ;; nothing to switch back to.
                                     (if orig-buffer
                                         (with-current-buffer orig-buffer
                                           (res))
                                         (res))
                                     res)))
                      (when (and split (not (= (- beg 1) split-start)))
                        (set! split-result
                              (cons (buffer-substring split-start (- beg 1))
                                    split-result)))
                      (cond
                       (text
                        ;; Handle flags.
                        (set! text
                              (format-spec--do-flags
                               (%emacs-format "%s" text)
                               (format-spec--parse-flags flags)
                               (and width (string-to-number width))
                               (and trunc
                                    (string-to-number (substring trunc 1)))))
                        ;; Insert first, to preserve text properties.
                        (insert-and-inherit text)
                        ;; Delete the specifier body.
                        (delete-region (point) (+ end (string-length text)))
                        ;; Delete the percent sign.
                        (delete-region (- beg 1) beg))
                       ((eq? ignore-missing 'delete)
                        ;; Delete the whole format spec.
                        (delete-region (- beg 1) end))
                       ((not ignore-missing)
                        (error "Invalid format character: `~a'" spec-char)))
                      (when split
                        (set! split-result
                              (cons (buffer-substring (- beg 1) (point))
                                    split-result))
                        (set! split-start (point)))))
                   ;; Signal an error on bogus format strings.
                   ((not ignore-missing)
                    (error "Invalid format string"))))
                (loop)))
            (if (not split)
                (buffer-string)
                (begin
                  (unless (= split-start (point-max))
                    (set! split-result
                          (cons (buffer-substring split-start (point-max))
                                split-result)))
                  (reverse split-result)))))))

    (define (format-spec--do-flags str flags width trunc)
      "Return STR formatted according to FLAGS, WIDTH, and TRUNC.
FLAGS is a list of keywords as returned by
`format-spec--parse-flags'.  WIDTH and TRUNC are either nil or
string widths corresponding to `format-spec' specifiers."
      ;; `format-spec.el:145'.
      ;;--------------------------------------------------------------
      (let ((diff #f) (str-width #f))
        ;; Truncate original string first, like `format' does.
        (when trunc
          (set! str-width (string-width str))
          (set! diff (- str-width trunc))
          (when (> diff 0)
            (set! str (if (memq ':chop-left flags)
                          (truncate-string-to-width str str-width diff)
                          (%emacs-format (%emacs-format "%%.%ds" trunc) str)))
            ;; We know the new width so save it for later.
            (set! str-width trunc)))
        ;; Pad or chop to width.
        (when width
          (set! str-width (or str-width (string-width str)))
          (set! diff (- width str-width))
          (cond ((zero? diff) #f)
                ((> diff 0)
                 (let ((pad (make-string diff
                                         (if (memq ':pad-zero flags)
                                             #\0 #\space))))
                   (set! str (if (memq ':pad-right flags)
                                 (concat str pad)
                                 (concat pad str)))))
                ((memq ':chop-left flags)
                 (set! str (truncate-string-to-width str str-width (- diff))))
                ((memq ':chop-right flags)
                 (set! str (%emacs-format
                            (%emacs-format "%%.%ds" width) str)))))
        ;; Fiddle case.
        (cond ((memq ':upcase flags) (upcase str))
              ((memq ':downcase flags) (downcase str))
              (else str))))

    (define (format-spec--parse-flags flags)
      "Convert sequence of FLAGS to list of human-readable keywords."
      ;; `format-spec.el:176'. Emacs's `mapcan' over a `pcase' becomes
      ;; one walk over the string's characters; see the header.
      ;;--------------------------------------------------------------
      (let loop ((i 0) (out '()))
        (if (or (not flags) (>= i (string-length flags)))
            (reverse out)
            (loop (+ i 1)
                  (case (string-ref flags i)
                    ((#\0) (cons ':pad-zero out))
                    ((#\-) (cons ':pad-right out))
                    ((#\<) (cons ':chop-left out))
                    ((#\>) (cons ':chop-right out))
                    ((#\^) (cons ':upcase out))
                    ((#\_) (cons ':downcase out))
                    (else out))))))

    (define (format-spec-make . pairs)
      "Return an alist suitable for use in `format-spec' based on PAIRS.
PAIRS is a property list with characters as keys."
      ;; `format-spec.el:190'.
      ;;--------------------------------------------------------------
      (let loop ((rest pairs) (alist '()))
        (cond ((null? rest) (reverse alist))
              ((not (pair? (cdr rest))) (error "Invalid list of pairs"))
              (else
               (loop (cddr rest)
                     (cons (cons (car rest) (cadr rest)) alist))))))))
