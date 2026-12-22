(define-library (schemacs vc ediff-hook)
  ;; GNU Emacs's `lisp/vc/ediff-hook.el' (Emacs 31.1): the four Ediff
  ;; menu keymaps - Compare, Merge, Apply Patch and Miscellanea - which
  ;; `lisp/loadup.el` preloads so `menu-bar.el`'s Tools menu can point
  ;; at them (`menu-bar.el:1899'-`:1905').
  ;;
  ;; **What is not carried, each for want of the command it names.**
  ;; The directory comparisons are not ported (the meta machinery is in
  ;; ediff-mult; ediff.el's directory-internal commands are its named
  ;; gaps), and neither are
  ;; `compare-windows' (window.el), `ediff-customize'? - no:
  ;; `ediff-customize' IS ported (ediff-help.scm) and its item is
  ;; here - and `ediff-documentation' (Info is not ported). The items
  ;; that name the missing commands are omitted, as `menu-bar.scm'
  ;; omits its own unported entries; the header of each menu section
  ;; lists them.
  ;;--------------------------------------------------------------
  (import
    (scheme base)
    ;; The key sequence a binding is written with, and the map it goes
    ;; into. **No ediff command is imported here**: the items hold
    ;; command *symbols* (Emacs's data, resolved by the command table at
    ;; click time), which keeps this library a leaf and avoids a cycle -
    ;; menu-bar imports it, and the ediff libraries below reach
    ;; `startup.scm`, which imports menu-bar.
    (only (schemacs keymap) make-sparse-keymap define-key)
    (only (schemacs subr) menu-bar-separator kbd))
  (export menu-bar-ediff-menu menu-bar-ediff-merge-menu
          menu-bar-epatch-menu menu-bar-ediff-misc-menu)
  (begin

    ;; "allow menus to be set up without ediff-wind.el being loaded" -
    ;; "initialize menu bar keymaps" (`ediff-hook.el:37')
    (define menu-bar-ediff-misc-menu
      (make-sparse-keymap "Ediff Miscellanea"))
    (define menu-bar-epatch-menu (make-sparse-keymap "Apply Patch"))
    (define menu-bar-ediff-merge-menu (make-sparse-keymap "Merge"))
    (define menu-bar-ediff-menu (make-sparse-keymap "Compare"))

    ;; define ediff compare menu
    ;;
    ;; Emacs defines, in this order: ediff-misc, its separator, window,
    ;; windows-linewise/wordwise, their separator, regions-linewise/
    ;; wordwise, their separator, dir-revision, revision,
    ;; separator-directories, directories3, directories,
    ;; separator-files, buffers3, files3, buffers, files. Only the ones
    ;; whose commands this tree has are carried (the omitted ones are
    ;; listed in the header); the source order is kept, because
    ;; `define-key' prepends and the display order is its reverse.
    (define-key menu-bar-ediff-menu (kbd "<ediff-misc>")
      `(menu-item "Ediff Miscellanea" ,menu-bar-ediff-misc-menu))
    (define-key menu-bar-ediff-menu (kbd "<separator-ediff-misc>")
      menu-bar-separator)
    (define-key menu-bar-ediff-menu (kbd "<ediff-windows-linewise>")
      '(menu-item "Windows Line-by-line..." ediff-windows-linewise
                  :help "Compare windows line-wise"))
    (define-key menu-bar-ediff-menu (kbd "<ediff-windows-wordwise>")
      '(menu-item "Windows Word-by-word..." ediff-windows-wordwise
                  :help "Compare windows word-wise"))
    (define-key menu-bar-ediff-menu (kbd "<separator-ediff-windows>")
      menu-bar-separator)
    (define-key menu-bar-ediff-menu (kbd "<ediff-regions-linewise>")
      '(menu-item "Regions Line-by-line..." ediff-regions-linewise
                  :help "Compare regions line-wise"))
    (define-key menu-bar-ediff-menu (kbd "<ediff-regions-wordwise>")
      '(menu-item "Regions Word-by-word..." ediff-regions-wordwise
                  :help "Compare regions word-wise"))
    (define-key menu-bar-ediff-menu (kbd "<separator-ediff-regions>")
      menu-bar-separator)
    (define-key menu-bar-ediff-menu (kbd "<ediff-revision>")
      '(menu-item "File with Revision..." ediff-revision
                  :help "Compare file with its older versions"))
    (define-key menu-bar-ediff-menu (kbd "<separator-ediff-files>")
      menu-bar-separator)
    (define-key menu-bar-ediff-menu (kbd "<ediff-buffers3>")
      '(menu-item "Three Buffers..." ediff-buffers3
                  :help "Compare three buffers simultaneously"))
    (define-key menu-bar-ediff-menu (kbd "<ediff-files3>")
      '(menu-item "Three Files..." ediff-files3
                  :help "Compare three files simultaneously"))
    (define-key menu-bar-ediff-menu (kbd "<ediff-buffers>")
      '(menu-item "Two Buffers..." ediff-buffers
                  :help "Compare two buffers simultaneously"))
    (define-key menu-bar-ediff-menu (kbd "<ediff-files>")
      '(menu-item "Two Files..." ediff-files
                  :help "Compare two files simultaneously"))

    ;; define ediff merge menu
    (define-key menu-bar-ediff-merge-menu
      (kbd "<ediff-merge-revisions-with-ancestor>")
      '(menu-item "Revisions with Ancestor..."
                  ediff-merge-revisions-with-ancestor
                  :help "Merge versions of the same file by comparing them with a common ancestor"))
    (define-key menu-bar-ediff-merge-menu
      (kbd "<ediff-merge-revisions>")
      '(menu-item "Revisions..." ediff-merge-revisions
                  :help "Merge versions of the same file (without using ancestor information)"))
    (define-key menu-bar-ediff-merge-menu (kbd "<separator-ediff-merge>")
      menu-bar-separator)
    (define-key menu-bar-ediff-merge-menu
      (kbd "<ediff-merge-buffers-with-ancestor>")
      '(menu-item "Buffers with Ancestor..."
                  ediff-merge-buffers-with-ancestor
                  :help "Merge buffers by comparing their contents with a common ancestor"))
    (define-key menu-bar-ediff-merge-menu (kbd "<ediff-merge-buffers>")
      '(menu-item "Buffers..." ediff-merge-buffers
                  :help "Merge buffers (without using ancestor information)"))
    (define-key menu-bar-ediff-merge-menu
      (kbd "<ediff-merge-files-with-ancestor>")
      '(menu-item "Files with Ancestor..." ediff-merge-files-with-ancestor
                  :help "Merge files by comparing them with a common ancestor"))
    (define-key menu-bar-ediff-merge-menu (kbd "<ediff-merge-files>")
      '(menu-item "Files..." ediff-merge-files
                  :help "Merge files (without using ancestor information)"))

    ;; define epatch menu
    (define-key menu-bar-epatch-menu (kbd "<ediff-patch-buffer>")
      '(menu-item "To a Buffer..." ediff-patch-buffer
                  :help "Apply a patch to the contents of a buffer"))
    (define-key menu-bar-epatch-menu (kbd "<ediff-patch-file>")
      '(menu-item "To a File..." ediff-patch-file
                  :help "Apply a patch to a file"))

    ;; define ediff miscellanea
    ;;
    ;; The C's toggle form is
    ;; `(:toggle . (eq (bound-and-true-p ediff-window-setup-function)
    ;; #'ediff-setup-windows-multiframe))'; this tree's menu evaluator
    ;; takes the expanded `(:toggle HEAD ARG...)` shape the other menus
    ;; here use, and the variable is a parameter read by calling.
    (define-key menu-bar-ediff-misc-menu (kbd "<emultiframe>")
      '(menu-item "Use separate control buffer frame"
                  ediff-toggle-multiframe
                  :help "Switch between the single-frame presentation mode and the multi-frame mode"
                  :button (:toggle eq (ediff-window-setup-function)
                                   ediff-setup-windows-multiframe)))
    (define-key menu-bar-ediff-misc-menu (kbd "<eregistry>")
      '(menu-item "List Ediff Sessions" ediff-show-registry
                  :help "List all active Ediff sessions; it is a convenient way to find and resume such a session"))
    (define-key menu-bar-ediff-misc-menu (kbd "<ediff-cust>")
      '(menu-item "Customize Ediff" ediff-customize
                  :help "Change some of the parameters that govern the behavior of Ediff"))))
