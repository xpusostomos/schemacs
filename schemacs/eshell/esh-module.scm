(define-library (schemacs eshell esh-module)
  ;; GNU Emacs's `lisp/eshell/esh-module.el' in the file's order: the
  ;; registry of optional Eshell extension modules and the functions
  ;; that load, initialize and unload them.
  ;;
  ;; Named departures (the full list is in DEPARTURES.md):
  ;;
  ;;   * `load`, `featurep` and `unload-feature` are Emacs's obarray
  ;;     machinery.  Here an Eshell module is the Guile library
  ;;     `(schemacs eshell FEATURE)' -- `(schemacs eshell em-alias)' for
  ;;     the feature `em-alias' -- and `resolve-module' loads it.
  ;;     A feature is "provided" when the parent module's submodule table
  ;;     has it, which is what `%eshell-feature-loaded?' asks; the check
  ;;     is not a public `featurep' name because the tree has no obarray.
  ;;   * Guile cannot unload a module.  `eshell-unload-modules' records
  ;;     the feature as unloaded (so `%eshell-feature-loaded?' answers
  ;;     false and a later load tries again) and reports success, but the
  ;;     code stays in memory; a later load reuses the already-loaded
  ;;     module instead of re-evaluating it.
  ;;   * `eshell-initialize-modules' looks for `MODULE-load-hook' and
  ;;     `MODULE-initialize' as exported bindings of the module's
  ;;     library rather than through `intern-soft`/`symbol-value`/
  ;;     `fboundp' and the obarray.  A module hook is a parameter here
  ;;     and `run-hooks` dereferences it.
  ;;   * `esh-module-loaddefs` (the generated file that gives Customize
  ;;     the module defgroups before the module files are loaded) does
  ;;     not exist in this tree: a module's defgroup is registered when
  ;;     the module's own library loads.  The `:type` of
  ;;     `eshell-modules-list` is nevertheless Emacs 31.1's own
  ;;     constructed value, transcribed with the module descriptions.
  ;;   * `eshell-module-unload-hook`'s default names a function defined
  ;;     later in the file, and a `define-custom' evaluates its standard
  ;;     when it is declared, so the default is installed after that
  ;;     function's definition.
  ;;--------------------------------------------------------------

  (import
    (scheme base)
    (only (guile)
          resolve-module module-submodules module-variable
          variable-bound? variable-ref hashq-ref hashq-set! parameter?
          make-hash-table)
    (only (schemacs custom) define-custom defgroup)
    (only (schemacs core byte-run) make-obsolete-variable)
    (only (schemacs core warnings) lwarn)
    (only (schemacs core syntax-macros) dolist)
    (only (schemacs fns) symbol-name concat)
    (only (schemacs subr) run-hooks)
    (only (schemacs buffer)
          current-buffer buffer-local-value set-buffer-local-value!
          hook-value)
    (only (schemacs editfns) message)
    (only (schemacs search) string-match match-string)
    (only (schemacs command) quit-condition?)
    (only (schemacs eshell esh-util) eshell-subgroups))

  (export
   eshell-module-unload-hook
   *eshell-module-loading-messages*
   *eshell-modules-list* eshell-modules-list set!eshell-modules-list
   eshell-module--feature-name
   eshell-using-module
   eshell-load-modules
   eshell-initialize-modules
   eshell-unload-modules
   eshell-unload-extension-modules)

  (begin

    (defgroup eshell-module ()
      "The `eshell-module' group is for Eshell extension modules, which
provide optional behavior which the user can enable or disable by
customizing the variable `eshell-modules-list'."
      :tag "Extension modules"
      :group 'eshell)

    ;;----------------------------------------------------------------
    ;; User Variables
    ;;----------------------------------------------------------------

    (define-custom eshell-module-unload-hook '()
      "A hook run when `eshell-module' is unloaded."
      :type 'hook
      :group 'eshell-module)
    (make-obsolete-variable 'eshell-module-unload-hook #f "30.1")

    (define-custom *eshell-module-loading-messages* #t
      "If non-nil, display messages when loading/unloading Eshell modules."
      :type 'boolean
      :group 'eshell-module
      :version "30.1")

    ;; Emacs evaluates `(append (list 'set ...) (mapcar ... (eshell-subgroups
    ;; 'eshell-module)) ...)' here, after `esh-module-loaddefs' has registered
    ;; every module's defgroup.  This tree has no loaddefs, so the resulting
    ;; type is Emacs 31.1's own value, transcribed.
        (define %eshell-modules-list-type
      '(set :tag "Supported modules" (const :tag "eshell-alias -- Command aliases" :link nil :doc "
Command aliases allow for easy definition of alternate commands.
 " eshell-alias) (const :tag "eshell-banner -- Login banner" :link nil :doc "
This sample module displays a welcome banner at login.
It exists so that others wishing to create their own Eshell extension
modules may have a simple template to begin with.
 " eshell-banner) (const :tag "eshell-basic -- Basic shell commands" :link nil :doc "
The \"basic\" code provides a set of convenience functions which
are traditionally considered shell builtins.  Since all of the
functionality provided by them is accessible through Lisp, they are
not really builtins at all, but offer a command-oriented way to do the
same thing.
 " eshell-basic) (const :tag "eshell-cmpl -- Argument completion" :link nil :doc "
This module provides a programmable completion function bound to
the TAB key, which allows for completing command names, file names,
variable names, arguments, etc.
 " eshell-cmpl) (const :tag "eshell-dirs -- Directory navigation" :link nil :doc "
Directory navigation involves changing directories, examining the
current directory, maintaining a directory stack, and also keeping
track of a history of the last directory locations the user was in.
Emacs does provide standard Lisp definitions of `pwd' and `cd', but
they lack somewhat in feel from the typical shell equivalents.
 " eshell-dirs) (const :tag "eshell-elecslash -- Electric forward slash" :link nil :doc "
Electric forward slash in remote Eshells.

This module helps with supplying absolute file name arguments to
remote commands.  After enabling it, typing a forward slash as
the first character of a command line argument will automatically
insert the Tramp prefix, /method:host:.  The automatic insertion
applies only when `default-directory' is remote and the command
is a Lisp function.

The result is that in most cases of supplying absolute file name
arguments to commands you should see the Tramp prefix inserted
automatically only when that's what you'd reasonably expect.
This frees you from having to keep track of whether commands are
Lisp functions or external when typing command line arguments.
 " eshell-elecslash) (const :tag "eshell-extpipe -- External pipelines" :link nil :doc "
Native shell pipelines.

This module lets you construct pipelines that use your operating
system's shell instead of Eshell's own pipelining support.  This
is especially relevant when executing commands on a remote
machine using Eshell's Tramp integration: using the remote
shell's pipelining avoids copying the data which will flow
through the pipeline to local Emacs buffers and then right back
again.
 " eshell-extpipe) (const :tag "eshell-glob -- Extended filename globbing" :link nil :doc "
This module provides extended globbing syntax, similar what is used
by zsh for filename generation.
 " eshell-glob) (const :tag "eshell-hist -- History list management" :link nil :doc "
This module provides command history management.
 " eshell-hist) (const :tag "eshell-ls -- Implementation of `ls' in Lisp" :link nil :doc "
This module implements the \"ls\" utility fully in Lisp.
If it is passed any unrecognized command switches, it will revert
to the operating system's version.  This version of \"ls\" uses
text properties to colorize its output based on the setting of
`eshell-ls-use-colors'.
 " eshell-ls) (const :tag "eshell-pred -- Value modifiers and predicates" :link nil :doc "
This module allows for predicates to be applied to globbing
patterns (similar to zsh), in addition to string modifiers which can
be applied either to globbing results, variable references, or just
ordinary strings.
 " eshell-pred) (const :tag "eshell-prompt -- Command prompts" :link nil :doc "
This module provides command prompts, and navigation between them,
as is common with most shells.
 " eshell-prompt) (const :tag "eshell-rebind -- Rebind keys at input" :link nil :doc "
This module allows for special keybindings that only take effect
while the point is in a region of input text.  The default
keybindings mimic the bindings used in other shells when the user
is editing new input text.

For example, it binds C-u to kill the current input text and C-w
to `backward-kill-word'.  If the history module is enabled, it
also binds C-p and C-n to move through the input history, etc.

If `eshell-confine-point-to-input' is non-nil, this module prevents
certain commands from causing the point to leave the input area, such
as `backward-word', `previous-line', etc.
 " eshell-rebind) (const :tag "eshell-script -- Running script files." :link nil :doc "
This module allows for the execution of files containing Eshell
commands, as a script file.
 " eshell-script) (const :tag "eshell-smart -- Smart display of output" :link nil :doc "
This module combines the facility of normal, modern shells with
some of the edit/review concepts inherent in the design of Plan 9's
9term.  See the docs for more details.

Most likely you will have to turn this option on and play around with
it to get a real sense of how it works.
 " eshell-smart) (const :tag "eshell-term -- Running visual commands" :link nil :doc "
This module causes visual commands (e.g., `vi') to be executed by
the `term' package, which comes with Emacs.  This package handles most
of the ANSI control codes, allowing curses-based applications to run
within an Emacs window.  The variable `eshell-visual-commands' defines
which commands are considered visual in nature.
 " eshell-term) (const :tag "eshell-tramp -- Tramp Eshell features" :link nil :doc "
This module defines commands that use Tramp in a way that is
  not transparent to the user.  So far, this includes only the
  built-in su, sudo and doas commands, which are not compatible
  with the full, external su, sudo, and doas commands, and
  require the user to understand how to use the Tramp sudo
  method.
 " eshell-tramp) (const :tag "eshell-unix -- UNIX commands in Lisp" :link nil :doc "
This module defines many of the more common UNIX utilities as
aliases implemented in Lisp.  These include mv, ln, cp, rm, etc.  If
the user passes arguments which are too complex, or are unrecognized
by the Lisp variant, the external version will be called (if
available).  The only reason not to use them would be because they are
usually much slower.  But in several cases their tight integration
with Eshell makes them more versatile than their traditional cousins
(such as being able to use `kill' to kill Eshell background processes
by name).
 " eshell-unix) (const :tag "eshell-xtra -- Extra alias functions" :link nil :doc "
This module defines some extra alias functions which are entirely
optional.  They can be viewed as samples for how to write Eshell alias
functions, or as aliases which make some of Emacs's behavior more
naturally accessible within Emacs.
 " eshell-xtra) (repeat :inline t :tag "Other modules" symbol)))

    (define-custom *eshell-modules-list*
      '(eshell-alias
        eshell-banner
        eshell-basic
        eshell-cmpl
        eshell-dirs
        eshell-extpipe
        eshell-glob
        eshell-hist
        eshell-ls
        eshell-pred
        eshell-prompt
        eshell-script
        eshell-term
        eshell-unix)
      "A list of optional add-on modules to be loaded by Eshell.
Changes will only take effect in future Eshell buffers."
      :type %eshell-modules-list-type
      :group 'eshell-module)

    ;; Emacs makes this option buffer-local in Eshell buffers (`esh-mode.el:384'
    ;; copies it with `setq-local'), so the global is the parameter and the
    ;; accessor reads the buffer's slot first.
    (define (eshell-modules-list . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (buffer-local-value buffer 'eshell-modules-list
                            (*eshell-modules-list*))))
    (define (set!eshell-modules-list value . rest)
      (let ((buffer (if (pair? rest) (car rest) (current-buffer))))
        (set-buffer-local-value! buffer 'eshell-modules-list value)))

    ;;----------------------------------------------------------------
    ;; Code
    ;;----------------------------------------------------------------

    (define (eshell-module--feature-name module . rest)
      "Get the feature name for the specified Eshell MODULE.
KIND can be either `core' for a core module or `extension' for an
extension module; if nil, KIND defaults to `extension'."
      (let* ((kind (if (pair? rest) (car rest) #f))
             (module-name (symbol-name module))
             (prefix (cond ((eq? kind 'core) "esh-")
                           ((or (eq? kind 'extension) (eq? kind #f)
                                (null? kind))
                            "em-")
                           (else
                            (error "Unknown module kind ~a" kind)))))
        (if (string-match "^eshell-\\(.*\\)" module-name)
            (concat prefix (match-string 1 module-name))
            (error "Invalid Eshell module name: ~a" module))))

    (define (eshell-using-module module)
      "Return non-nil if a certain Eshell MODULE is in use.
The MODULE should be a symbol corresponding to that module's
customization group.  Example: `eshell-cmpl' for that module."
      (memq module (or (eshell-modules-list) '())))

    ;; The features this module was asked to unload.  `featurep' would
    ;; answer false for these; Guile's module stays loaded (see the header).
    (define %eshell-unloaded-features (make-hash-table))

    (define (%eshell-feature-loaded? feature)
      ;; Emacs's `(featurep feature)`: true when the module's library has
      ;; been loaded into the `(schemacs eshell)' namespace.
      (and (not (hashq-ref %eshell-unloaded-features feature #f))
           (let* ((parent (resolve-module '(schemacs eshell) #f))
                  (subs (and parent (module-submodules parent))))
             (and subs (hashq-ref subs feature #f) #t))))

    (define (%eshell-load-module-library! feature)
      ;; Emacs's `(load FEATURE nil t)': load the library if it is not
      ;; loaded, signalling on failure.  Library = `(schemacs eshell FEATURE)'.
      (resolve-module (list 'schemacs 'eshell feature))
      (hashq-set! %eshell-unloaded-features feature #f))

    (define (%eshell-unload-module-feature! feature)
      ;; Guile has no `unload-feature'; record the feature as unloaded so
      ;; `%eshell-feature-loaded?' answers false.
      (hashq-set! %eshell-unloaded-features feature #t))

    (define (%eshell-run-module-load-hook load-hook)
      ;; `run-hooks' with a hook parameter or a list; a module's hook may
      ;; be either.
      (run-hooks load-hook))

    (define (%eshell-module-hook-list load-hook)
      ;; The list a module hook stands for: Emacs's `symbol-value'.
      (cond ((parameter? load-hook) (hook-value load-hook))
            ((or (pair? load-hook) (null? load-hook)) load-hook)
            (else '())))

    (define (eshell-load-modules modules)
      "Load Eshell MODULES into memory.
This will cause any global variables they define to be visible so
that other modules can take advantage of their functionality if
desired."
      (let ((verbose (*eshell-module-loading-messages*)))
        (dolist (module modules)
          (let ((module-feature-name (eshell-module--feature-name module)))
            (unless (%eshell-feature-loaded?
                     (string->symbol module-feature-name))
              (when verbose (message "Loading %s..." module))
              (guard (ex ((quit-condition? ex) (raise ex))
                         (else
                          (when verbose
                            (message "Loading %s...failed" module))
                          (lwarn 'eshell ':error
                                 "Unable to load Eshell module `%s'"
                                 module)))
                (%eshell-load-module-library!
                 (string->symbol module-feature-name))
                (when verbose (message "Loading %s...done" module))))))
        #f))

    (define (eshell-initialize-modules modules)
      "Initialize Eshell MODULES.
This calls `MODULE-load-hook' and `MODULE-initialize' for each
MODULE, if they're defined."
      (dolist (module modules)
        (let* ;; The module symbol does not say whether its library is
              ;; a core `esh-*` or an extension `em-*` one (`eshell-arg`
              ;; and `eshell-alias` both start `eshell-`); Emacs finds the
              ;; function in one obarray, so here we look in whichever
              ;; library exists. Core first, extension second.
              ((core-feature (string->symbol
                              (eshell-module--feature-name module 'core)))
               (extension-feature
                (string->symbol
                 (eshell-module--feature-name module 'extension)))
               (feature (cond ((%eshell-feature-loaded? core-feature)
                               core-feature)
                              ((%eshell-feature-loaded? extension-feature)
                               extension-feature)
                              (else #f)))
               (lib (and feature
                         (resolve-module (list 'schemacs 'eshell feature)
                                         #f)))
               (load-hook-name
                (string->symbol
                 (concat (symbol-name module) "-load-hook")))
               (initfunc-name
                (string->symbol
                 (concat (symbol-name module) "-initialize")))
               (load-hook-var (and lib (module-variable lib load-hook-name)))
               (initfunc-var (and lib (module-variable lib initfunc-name)))
               (initfunc (and initfunc-var
                              (variable-bound? initfunc-var)
                              (variable-ref initfunc-var))))
          (when (and load-hook-var (variable-bound? load-hook-var))
            (let ((load-hook (variable-ref load-hook-var)))
              (if (and (procedure? initfunc)
                       (memq initfunc
                             (%eshell-module-hook-list load-hook)))
                  (set! initfunc #f))
              (%eshell-run-module-load-hook load-hook)))
          ;; So we don't need the -initialize functions on the hooks (bug#5375).
          (and initfunc (procedure? initfunc) (initfunc))))
      #f)

    (define (eshell-unload-modules modules . rest)
      "Try to unload the specified Eshell MODULES.
KIND can be either `core' for core modules or `extension' for
extension modules; if nil, KIND defaults to `extension'."
      ;; We're about to unload this module, but we need to remember whether
      ;; to print messages.
      (let* ((kind (if (pair? rest) (car rest) #f))
             (verbose (*eshell-module-loading-messages*)))
        (dolist (module modules)
          (let* ((module-feature-name
                  (eshell-module--feature-name module kind))
                 (module-feature (string->symbol module-feature-name)))
            (when (%eshell-feature-loaded? module-feature)
              (when verbose (message "Unloading %s..." module))
              (guard (ex ((quit-condition? ex) (raise ex))
                         (else
                          (when verbose
                            (message "Unloading %s...failed" module))
                          (lwarn 'eshell ':error
                                 "Unable to unload Eshell module `%s'"
                                 module)))
                (%eshell-unload-module-feature! module-feature)
                (when verbose (message "Unloading %s...done" module))))))
        #f))

    (define (eshell-unload-extension-modules)
      "Try to unload all currently-loaded Eshell extension modules."
      (eshell-unload-modules (eshell-subgroups 'eshell-module)))

    ;; The default names `eshell-unload-extension-modules`, defined just
    ;; above; install it now that the procedure exists.
    (eshell-module-unload-hook (list eshell-unload-extension-modules))

    ))
