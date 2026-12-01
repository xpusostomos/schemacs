(define-library (schemacs lpr)
  ;; GNU Emacs's `lisp/lpr.el', whole: "Commands to send the region or a
  ;; buffer to your printer.  Entry points are `lpr-buffer',
  ;; `print-buffer', `lpr-region', or `print-region'; option variables
  ;; include `printer-name', `lpr-switches' and `lpr-command'."
  ;;
  ;; This is the file `dired-aux.el`'s `dired-do-print` stands on.
  ;;
  ;; **The MS-DOS/Windows arms are carried as constants**: `system-type`
  ;; is `gnu/linux` here, so `lpr-windows-system` and `lpr-lp-system` are
  ;; both false, `printer-name` defaults nil and `print-region-function`
  ;; is `call-process-region` - the POSIX answer. The
  ;; `w32-direct-print-region-function` arm has no counterpart and cannot
  ;; be taken.
  ;;
  ;; **`tab-width` is the buffer's slot**, as Emacs's `DEFVAR_PER_BUFFER`
  ;; is: `print-region-1` reads the source buffer's with
  ;; `buffer-tab-width` and, after switching to the spool buffer, writes
  ;; it back with `set!buffer-tab-width` - the C's `(setq tab-width
  ;; width)` - because the spool buffer would otherwise default to 8 and
  ;; `untabify` (whose `current-column`/`indent-to` read the slot) would
  ;; expand the tabs wrongly. The `*tab-width*` parameter is the
  ;; *display* width code's reader and is not consulted here, as the C's
  ;; buffer-local read is not the global one.
  ;;
  ;; **`lpr-eval-switch`'s symbol arm is Emacs's `symbol-value`**, which a
  ;; Scheme binding cannot provide; the tree's register of customizable
  ;; variables (`custom--getter`) is the nearest thing, and a symbol that
  ;; names no `define-custom` signals - Emacs's void-variable, with a
  ;; different message.
  ;;
  ;; `lpr-flatten-list` is `flatten-tree` under its obsolete name
  ;; (`lpr.el:330`); the obsoletion marker is written with
  ;; `define-obsolete-function-alias`, as Emacs's own line does.

  (import
    (scheme base)
    (scheme char)
    (only (schemacs custom) define-custom defgroup custom--getter)
    (only (schemacs command) define-command)
    (only (schemacs core byte-run) define-obsolete-function-alias)
    (only (schemacs buffer)
          buffer-name buffer-tab-width current-buffer erase-buffer
          get-buffer-create set!buffer-tab-width set-buffer
          with-current-buffer)
    (only (schemacs data) /=)
    (only (schemacs editfns)
          buffer-string format goto-char insert insert-buffer-substring
          message narrow-to-region point-min point-max point-marker
          preceding-char region-beginning region-end save-excursion
          save-restriction widen)
    (only (schemacs cmds) delete-char)
    (only (schemacs search) re-search-forward)
    (only (schemacs simple) count-lines)
    (only (schemacs marker) markerp set-marker)
    (only (schemacs eval) funcall)
    (only (schemacs callproc) call-process-region)
    (only (schemacs tabify) untabify)
    (only (schemacs coding) *coding-system-for-read* *coding-system-for-write*)
    (only (schemacs files) buffer-file-coding-system y-or-n-p)
    (only (schemacs fns)
          concat identity mapcar mapconcat nconc string-lessp)
    (only (schemacs subr) flatten-tree user-error with-temp-buffer))

  (export lpr-buffer print-buffer lpr-region print-region
          print-region-1 lpr-print-region print-region-new-buffer
          printify-region lpr-eval-switch lpr-flatten-list
          lpr-windows-system lpr-lp-system
          printer-name lpr-switches lpr-add-switches lpr-printer-switch
          lpr-command lpr-headers-switches print-region-function
          lpr-page-header-program lpr-page-header-switches)

  (begin

    (define lpr-windows-system #f)
    ;; ^ GNU Emacs's `lpr-windows-system` (`lpr.el:33`): "Non-nil if
    ;; running on MS-DOS or MS Windows." The C's value is
    ;; `(memq system-type '(ms-dos windows-nt))`; `system-type` is
    ;; `gnu/linux` here, and neither symbol is in that list.

    (define lpr-lp-system #f)
    ;; ^ GNU Emacs's `lpr-lp-system` (`lpr.el:38`): "Non-nil if running
    ;; on a system type that uses the \"lp\" command." - the C's
    ;; `(memq system-type '(usg-unix-v hpux))`, false here.

    (defgroup lpr ()
      "Print Emacs buffer on line printer."
      :group 'text)

    (define-custom printer-name #f
      "The name of a local printer to which data is sent for printing.
\(Note that PostScript files are sent to `ps-printer-name', which see.)

On Unix-like systems, a string value should be a name understood by
lpr's -P option; otherwise the value should be nil.

On MS-DOS and MS-Windows systems, a string value is taken as the name of
a printer device or port, provided `lpr-command' is set to \"\".
Typical non-default settings would be \"LPT1\" to \"LPT3\" for parallel
printers, or \"COM1\" to \"COM4\" or \"AUX\" for serial printers, or
\"//hostname/printer\" for a shared network printer.  You can also set
it to the name of a file, in which case the output gets appended to that
file.  If you want to discard the printed output, set this to \"NUL\"."
      :type '(choice :menu-tag "Printer Name"
                     :tag "Printer Name"
                     (const :tag "Default" nil)
                     ;; could use string but then we lose completion for files.
                     (file :tag "Name")))
    ;; ^ GNU Emacs's `printer-name` (`lpr.el:47`). The C's standard value
    ;; is `(and (eq system-type 'ms-dos) "PRN")`, which is nil here.

    (define-custom lpr-switches '()
      "List of strings to pass as extra options for the printer program.
It is recommended to set `printer-name' instead of including an explicit
switch on this list.
See `lpr-command'."
      :type '(repeat (string :tag "Argument")))
    ;; ^ GNU Emacs's `lpr-switches` (`lpr.el:69`).

    (define-custom lpr-add-switches #t
      "Non-nil means construct `-T' and `-J' options for the printer program.
These are made assuming that the program is `lpr';
if you are using some other incompatible printer program,
this variable should be nil."
      :type 'boolean)
    ;; ^ GNU Emacs's `lpr-add-switches` (`lpr.el:76`): its standard value
    ;; is `(not (not (memq system-type '(berkeley-unix gnu/linux))))`,
    ;; true on this platform.

    (define-custom lpr-printer-switch "-P"
      "Printer switch, that is, something like \"-P\", \"-d \", \"/D:\", etc.
This switch is used in conjunction with `printer-name'."
      :type '(choice :menu-tag "Printer Name Switch"
                     :tag "Printer Name Switch"
                     (const :tag "None" nil)
                     (string :tag "Printer Switch")))
    ;; ^ GNU Emacs's `lpr-printer-switch` (`lpr.el:84`): its standard
    ;; value is `"-d "` when `lpr-lp-system` (false here), else `"-P"`.

    (define-custom lpr-command "lpr"
      "Name of program for printing a file.

On MS-DOS and MS-Windows systems, if the value is an empty string then
Emacs will write directly to the printer port named by `printer-name'.
The programs `print' and `nprint' (the standard print programs on
Windows NT and Novell Netware respectively) are handled specially, using
`printer-name' as the destination for output; any other program is
treated like `lpr' except that an explicit filename is given as the last
argument."
      :type 'string)
    ;; ^ GNU Emacs's `lpr-command` (`lpr.el:96`). The C's `cond` answers
    ;; `""` on Windows, `"lp"` on an lp system and `"lpr"` otherwise.

    ;; Default is nil, because that enables us to use pr -f
    ;; which is more reliable than pr with no args, which is what lpr -p does.
    (define-custom lpr-headers-switches #f
      "List of strings of options to request page headings in the printer program.
If nil, we run `lpr-page-header-program' to make page headings
and print the result."
      :type '(choice (const nil)
                     (string :tag "Single argument")
                     (repeat :tag "Multiple arguments" (string :tag "Argument"))))
    ;; ^ GNU Emacs's `lpr-headers-switches` (`lpr.el:117`).

    (define-custom print-region-function call-process-region
      "Function to call to print the region on a printer.
See definition of `print-region-1' for calling conventions."
      :type 'function)
    ;; ^ GNU Emacs's `print-region-function` (`lpr.el:125`). The C's
    ;; Windows arm is a constant false here (see the header), so its
    ;; POSIX arm - `#'call-process-region` - is the value.

    (define-custom lpr-page-header-program "pr"
      "Name of program for adding page headers to a file."
      :type 'string)
    ;; ^ GNU Emacs's `lpr-page-header-program` (`lpr.el:135`).

    ;; Berkeley systems support -F, and GNU pr supports both -f and -F,
    ;; So it looks like -F is a better default.
    (define-custom lpr-page-header-switches '("-h" "%s" "-F")
      "List of strings to use as options for the page-header-generating program.
If `%s' appears in any of the strings, it is substituted by the page title.
Note that for correct quoting, `%s' should normally be a separate element.
The variable `lpr-page-header-program' specifies the program to use."
      :type '(repeat string))
    ;; ^ GNU Emacs's `lpr-page-header-switches` (`lpr.el:141`).

    (define-command (lpr-buffer)
      "Print buffer contents without pagination or page headers.
See the variables `lpr-switches' and `lpr-command'
for customization of the printer command."
      ;; `lpr.el:149`.
      ;;--------------------------------------------------------------
      (interactive
       (if (y-or-n-p "Send current buffer to default printer? ")
           '()
           (error "Canceled")))
      (print-region-1 (point-min) (point-max) (lpr-switches) #f))

    (define-command (print-buffer)
      "Paginate and print buffer contents.

The variable `lpr-headers-switches' controls how to paginate.
If it is nil (the default), we run the `pr' program (or whatever program
`lpr-page-header-program' specifies) to paginate.
`lpr-page-header-switches' specifies the switches for that program.

Otherwise, the switches in `lpr-headers-switches' are used
in the print command itself; we expect them to request pagination.

See the variables `lpr-switches' and `lpr-command'
for further customization of the printer command."
      ;; `lpr.el:158`.
      ;;--------------------------------------------------------------
      (interactive
       (if (y-or-n-p "Send current buffer to default printer? ")
           '()
           (error "Canceled")))
      (print-region-1 (point-min) (point-max) (lpr-switches) #t))

    (define-command (lpr-region start end)
      "Print region contents without pagination or page headers.
See the variables `lpr-switches' and `lpr-command'
for customization of the printer command."
      ;; `lpr.el:177`.
      ;;--------------------------------------------------------------
      (interactive
       (if (y-or-n-p "Send selected text to default printer? ")
           (list (region-beginning) (region-end))
           (error "Canceled")))
      (print-region-1 start end (lpr-switches) #f))

    (define-command (print-region start end)
      "Paginate and print the region contents.

The variable `lpr-headers-switches' controls how to paginate.
If it is nil (the default), we run the `pr' program (or whatever program
`lpr-page-header-program' specifies) to paginate.
`lpr-page-header-switches' specifies the switches for that program.

Otherwise, the switches in `lpr-headers-switches' are used
in the print command itself; we expect them to request pagination.

See the variables `lpr-switches' and `lpr-command'
for further customization of the printer command."
      ;; `lpr.el:188`.
      ;;--------------------------------------------------------------
      (interactive
       (if (y-or-n-p "Send selected text to default printer? ")
           (list (region-beginning) (region-end))
           (error "Canceled")))
      (print-region-1 start end (lpr-switches) #t))

    (define (print-region-1 start end switches page-headers)
      ;; `lpr.el:208`.
      ;;
      ;; **The C's `and` here is an `if`**: it is `(and page-headers
      ;; lpr-headers-switches (setq switches ...))`, and `setq`'s value
      ;; is the list - the `and`'s value is never read, so the `if` is
      ;; the same statement without depending on Scheme's `set!` answer.
      ;;--------------------------------------------------------------
      (if (and page-headers (lpr-headers-switches))
          ;; It's possible to use an lpr option to get page headers.
          (set! switches (append (if (string? (lpr-headers-switches))
                                     (list (lpr-headers-switches))
                                     (lpr-headers-switches))
                                 switches)))
      ;; On some MIPS system, having a space in the job name
      ;; crashes the printer demon.  But using dashes looks ugly
      ;; and it seems to annoying to do for that MIPS system.
      (save-excursion
        (let ((name (concat (buffer-name) " Emacs buffer"))
              (width (buffer-tab-width (current-buffer))))
          ;; "Make pipes use the same coding system as writing the
          ;; buffer to a file would" (`lpr.el:221`): both variables are
          ;; `let`-bound (dynamically) around the whole spool, which is
          ;; `parameterize` here.
          (parameterize ((*coding-system-for-write*
                          (or (*coding-system-for-write*)
                              (buffer-file-coding-system (current-buffer))))
                         (*coding-system-for-read*
                          (or (*coding-system-for-read*)
                              (buffer-file-coding-system (current-buffer)))))
            (if (/= (buffer-tab-width (current-buffer)) 8)
                (let ((new-coords (print-region-new-buffer start end)))
                  (set! start (car new-coords))
                  (set! end (cdr new-coords))
                  ;; The C's `(setq tab-width width)`: the spool buffer
                  ;; is a new buffer, whose tab-width would otherwise be
                  ;; 8 - and `untabify` reads the slot it is in.
                  (set!buffer-tab-width (current-buffer) width)
                  (save-excursion
                    (goto-char end)
                    (set! end (point-marker)))
                  (untabify (point-min) (point-max))))
            (if page-headers
                (if (lpr-headers-switches)
                    ;; We handled this above by modifying SWITCHES.
                    #f
                    ;; Run a separate program to get page headers.
                    ;; Emacs's `if` has two else forms (`lpr.el:241`,
                    ;; `:246`): the spool the header program rewrites,
                    ;; and the range that then covers it all.
                    (begin
                      (let ((new-coords (print-region-new-buffer start end)))
                        (apply call-process-region
                               (car new-coords) (cdr new-coords)
                               (lpr-page-header-program) #t #t #f
                               (mapcar (lambda (e) (format e name))
                                       (lpr-page-header-switches))))
                      (set! start (point-min))
                      (set! end (point-max)))))
            (lpr-print-region start end switches name)))))

    (define (lpr-print-region start end switches name)
      ;; `lpr.el:250`.
      ;;--------------------------------------------------------------
      (let ((buf (current-buffer))
            (nswitches (flatten-tree
                        (mapcar lpr-eval-switch ; Dynamic evaluation
                                switches)))
            (switch-string (if (pair? switches)
                               (concat " with options "
                                       (mapconcat identity switches " "))
                               "")))
        (message "Spooling%s..." switch-string)
        (with-temp-buffer
          (let ((retval
                 (let ((tempbuf (current-buffer)))
                   (with-current-buffer buf
                     (apply (or (print-region-function) call-process-region)
                            start end (lpr-command)
                            #f tempbuf #f
                            (nconc (and name (lpr-add-switches)
                                        (list "-J" name))
                                   ;; These belong in pr if we are using that.
                                   (and name (lpr-add-switches)
                                        (lpr-headers-switches)
                                        (list "-T" name))
                                   (and (string? (printer-name))
                                        (string-lessp "" (printer-name))
                                        (list (concat (lpr-printer-switch)
                                                      (printer-name))))
                                   nswitches))))))
            (if (markerp end)
                (set-marker end #f))
            (let ((lines (count-lines (point-min) (point-max))))
              (funcall (if (or (not retval) (eqv? retval 0))
                           message user-error)
                       "Spooling%s...done%s%s" switch-string
                       (cond ((= lines 0) "")
                             ((= lines 1) ": ")
                             (else ":\n"))
                       (buffer-string)))))))

    ;; This function copies the text between start and end
    ;; into a new buffer, makes that buffer current.
    ;; It returns the new range to print from the new current buffer
    ;; as (START . END).

    (define (print-region-new-buffer ostart oend)
      ;; `lpr.el:292`.
      ;;--------------------------------------------------------------
      (if (string=? (buffer-name) " *spool temp*")
          (cons ostart oend)
          (let ((oldbuf (current-buffer)))
            (set-buffer (get-buffer-create " *spool temp*"))
            (widen)
            (erase-buffer)
            (insert-buffer-substring oldbuf ostart oend)
            (cons (point-min) (point-max)))))

    (define-command (printify-region begin end)
      "Replace nonprinting characters in region with printable representations.
The printable representations use ^ (for ASCII control characters) or hex.
The characters tab, linefeed, space, return and formfeed are not affected."
      ;; `lpr.el:302`.
      ;;
      ;; The C's regexp is the string `"[\^@-\^h\^k\^n-\^_\177-\377]"`,
      ;; whose `\^` escapes the *Lisp reader* turns into the control
      ;; characters before the regexp engine sees them: the class is
      ;; 0-8, 11, 14-31 and 127-255.
      ;;
      ;; **Deliberate departure, and not to be "fixed" (2026-12-01):
      ;; the rule is on characters, so it does not depend on how the
      ;; text is stored.** Emacs's literal is a *unibyte* string, so
      ;; in a multibyte buffer its 128-255 half matches only raw-byte
      ;; characters (the bytes it was written for) and leaves
      ;; ordinary Latin-1 characters like e-acute alone: the same
      ;; region prints differently depending on which coding system
      ;; read the file, which is a defect of a literal inherited from
      ;; a unibyte world, not a rule. In that world the class means
      ;; "everything outside printable ASCII, hexified" - the
      ;; docstring's "or hex" - and this tree keeps that meaning with
      ;; a code-point range, so a decoded e-acute is hexified the
      ;; same way whichever coding system read it. Raw bytes still
      ;; match (the engine's charset test takes a byte character
      ;; through its byte value, in the same 0-255 bitmap); they
      ;; print `\fffd' because `preceding-char' renders the eight-bit
      ;; character as U+FFFD. See DEPARTURES.md; do not add
      ;; unibyte-pattern machinery here to match Emacs.
      ;;
      ;; **No semicolons after the `\x` escapes**: Guile's reader does
      ;; not consume the `;` terminator (`"\x00;"` is two characters,
      ;; 0 and 59 - measured, and `files.scm` records the same trap),
      ;; so each escape ends at the next non-hex character instead.
      ;;--------------------------------------------------------------
      (interactive "r")
      (save-excursion
        (save-restriction
          (narrow-to-region begin end)
          (goto-char (point-min))
          (let ((c #f))
            ;; Emacs's `while` - repeat while the search finds a
            ;; character - as a named `let`.
            (let loop ()
              (when (re-search-forward
                     "[\x00-\x08\x0b\x0e-\x1f\x7f-\xff]" #f #t)
                (set! c (preceding-char))
                (delete-char -1)
                (insert (if (< (char->integer c) #x20)
                            (format "\\^%c" (+ (char->integer c) (char->integer #\@)))
                            (format "\\%02x" (char->integer c))))
                (loop)))))))

    ;; Dynamic evaluation
    (define (lpr-eval-switch arg)
      ;; `lpr.el:323`. The C's `symbol-value` arm is the customizable
      ;; variable registry here (see the header).
      ;;--------------------------------------------------------------
      (cond ((string? arg) arg)
            ((procedure? arg) (funcall arg))
            ;; The reader takes the symbol and ignores it - the calling
            ;; convention `custom.scm` records - so the value is the
            ;; call's answer, which is Emacs's `symbol-value`.
            ((symbol? arg) ((custom--getter arg) arg))
            ((pair? arg) (apply (car arg) (cdr arg)))
            (else #f)))

    (define-obsolete-function-alias lpr-flatten-list flatten-tree "27.1")
    ;; ^ `lpr.el:330`: `(define-obsolete-function-alias 'lpr-flatten-list
    ;; #'flatten-tree "27.1")`.

    ))
