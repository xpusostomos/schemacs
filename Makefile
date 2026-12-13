# Makefile -- build, install and package guile-schemacs.
#
# Guile has no `guild install'.  What it does sanction is the three pieces this
# file drives:
#
#   guile-config info VAR   where Guile looks for modules
#   guild compile           how to compile one
#   guild use2dot           what a module depends on
#
#   make                    compile every module into build/
#   make test               run the test suites
#   make install            into $(PREFIX), default /usr/local, with .go files
#   make install-local      into ~/.local, with .go files
#   make uninstall          remove what install put there
#   make install-omarchy-hooks  this user's Omarchy theme/font hooks
#   make clean              remove build/
#
# Both installs also put man/schemacs.1 where man(1) looks for it: PREFIX's
# share/man/man1, or ~/.local/share/man/man1.

GUILE ?= guile
GUILD ?= guild

# The directory-version Guile uses ("3.0", not "3.0.11").
EFFVER := $(shell $(GUILE) -q -c '(display (effective-version))')

# Where a system-wide install belongs -- ask Guile rather than hardcode.
GUILE_SITEDIR   := $(shell guile-config info sitedir)
GUILE_CCACHEDIR := $(shell guile-config info siteccachedir)

# --- install layout ---------------------------------------------------------
# DESTDIR is honoured, so a package can stage into a chroot:
#   make install DESTDIR=$(pkgdir) PREFIX=/usr
PREFIX    ?= /usr
BINDIR    ?= $(PREFIX)/bin
MANDIR    ?= $(PREFIX)/share/man
MAN1DIR   ?= $(MANDIR)/man1
SITEDIR   ?= $(PREFIX)/share/guile/site/$(EFFVER)
CCACHEDIR ?= $(PREFIX)/lib/guile/$(EFFVER)/site-ccache

# Guile's auto-compile cache lives under $XDG_CACHE_HOME when that is set and
# $HOME/.cache otherwise.  Honour the same rule it does, or the targets below
# look in a directory Guile never writes to.
CACHEHOME ?= $(if $(XDG_CACHE_HOME),$(XDG_CACHE_HOME),$(HOME)/.cache)

LOCALPREFIX    ?= $(HOME)/.local
LOCALBINDIR    ?= $(LOCALPREFIX)/bin
LOCALMANDIR    ?= $(LOCALPREFIX)/share/man
LOCALMAN1DIR   ?= $(LOCALMANDIR)/man1
LOCALSITEDIR   ?= $(LOCALPREFIX)/share/guile/site/$(EFFVER)
LOCALCCACHEDIR ?= $(LOCALPREFIX)/lib/guile/$(EFFVER)/site-ccache

# --- the manual pages --------------------------------------------------------
# Nroff sources in man/, installed as they stand.  man-db reads an uncompressed
# page perfectly well, so nothing here depends on gzip; a packager who wants
# /usr/share/man/man1/schemacs.1.gz can gzip the installed file.
MANPAGES := $(wildcard man/*.1)

# --- what is a module and what is a script ----------------------------------
# Every .scm with a define-module is a module: it is compiled and installed
# under the site directory, its .go under the site ccache.  
# bin/ holds launchers, installed as they stand.

# WHERE A SHARED LIBRARY LIVES, for the COMPILE step and not just for running.
#
# `(schemacs repl)' imports `(scheme-utils repl server)', so `guild compile' has
# to be able to find it - and Guile does NOT search the user's own site directory
# (measured: the default %load-path has nothing under $HOME). The launcher
# (`bin/se') adds it for RUNNING; this is what adds it for BUILDING, and without
# it `make install' fails on repl.scm with "no code for module
# (scheme-utils repl server)".
#
# Overridable, because a different machine may keep the library elsewhere, or
# have it installed system-wide - in which case `make SHARED_SITE=' is right and
# this contributes nothing.
SHARED_SITE ?= $(if $(XDG_DATA_HOME),$(XDG_DATA_HOME),$(HOME)/.local/share)/guile/site/$(EFFVER)
# Only if it is there: a checkout that does not use a shared library at all
# should not have a load path entry for a directory that does not exist.
LOADPATH_FLAGS := -L . $(if $(wildcard $(SHARED_SITE)),-L $(SHARED_SITE),)

# **THE SAME ENTRIES, REVERSED, FOR `guild compile`.** `guild compile`
# PREPENDS each `-L` to `%load-path` as it reads it (measured), so
# `-L . -L $(SHARED_SITE)` leaves the shared site directory in FRONT of the
# tree - and when that directory holds an installed `schemacs/` (which
# `make install-local` puts there), an import resolves to the snapshot, not
# the tree. Measured: after the transient frame-geometry pass added
# `display-set-frame-position` to `dispnew.scm`, `make` failed compiling
# `pgtk.scm` with "no binding `display-set-frame-position' in module
# (schemacs dispnew)" while the same file compiled from the tree with
# `guile -c '(compile-file ...)'`; the interface being read was the
# installed Dec-2 snapshot. Naming the shared site first here leaves the
# tree in front. `LOADPATH_FLAGS` above stays in normal order for the
# `$(GUILE) ... -c '(compile-file ...)'` rules, which do not reverse it.
GUILD_LOADPATH_FLAGS := $(if $(wildcard $(SHARED_SITE)),-L $(SHARED_SITE),) -L .

DIRS    := schemacs
SCRIPTS := script/prelude.scm
# Every .scm under the tree, not only at its top: `schemacs/external/` and the
# front ends below it hold libraries too, and a file left out of MODULES is one
# `make install` never copies.
MODULES := $(filter-out $(SCRIPTS),$(shell find $(DIRS) -name '*.scm' \
                     ! -name '*-tests.scm' ! -name '*~'))
GOS     := $(patsubst %.scm,build/%.go,$(MODULES))

# What gets installed from the tree: every file under $(DIRS) except editor
# backups.  `cp -r $(DIRS)' carried foo.scm~ along with foo.scm, so whatever an
# editor left lying in the working tree ended up in the system's site directory
# -- where nothing ever removes it.  One file at a time, by name, with `find'
# rather than a wildcard so the list holds files and not directories.
#
# **AND NOT THE TESTS.** They are part of the TREE and not of the program: the
# editor never loads one, `make test` runs them from here, and an installed
# `test/foo-test.scm` is a file no user wants in their site
# directory. Worse, its `.go` was INSTALLED TOO, into the site ccache - where a
# stale compiled INTERFACE shadows the tree's source the next time `make` runs
# and Guile resolves `(schemacs something)' through it. Measured: a rebuild
# failed with "no binding `repl-endpoint' in module (schemacs repl-client)" from
# a client that plainly had it, because the interface being read was the
# installed one.
SOURCES := $(shell find $(DIRS) -type f ! -name '*~' ! -name '*-tests.scm')

all: $(GOS)

# -L . so a module's own imports resolve from the tree while it compiles, and
# SHARED_SITE so an import from a shared library resolves too.
build/%.go: %.scm
	@mkdir -p $(dir $@)
	$(GUILD) compile $(GUILD_LOADPATH_FLAGS) -o $@ $<

# **cc-cmds is compiled at -O1, on purpose.**  Guile 3.0.11's optimizer
# miscompiles `c-append-backslashes-forward' at its default level (2): the
# compiled procedure segfaults in `vm_regular_engine' when point is on a
# string literal's backslash-continued line.  Levels 0 and 1 are correct;
# measured, the crash needs the `(< col column)' branch of the function's
# cond to be compiled into it.  The same miscompilation is in the tree
# before this note (HEAD crashes too), so it is a Guile bug and not the
# port's; see DEPARTURES.md's "c-append-backslashes-forward" section.
build/schemacs/progmodes/cc-cmds.go: schemacs/progmodes/cc-cmds.scm
	@mkdir -p $(dir $@)
	$(GUILE) $(LOADPATH_FLAGS) -c '(compile-file "schemacs/progmodes/cc-cmds.scm" #:output-file "$@" #:optimization-level 1)'

# **process.scm is compiled at -O1 for the same reason.**  Compiled at the
# default level, `(accept-process-output #f 0.05)' - the WAIT-PROCESS = nil
# form of the C, "wait for output from any process" - segfaults, while the
# interpreted and -O1 forms answer normally.  Measured on 3.0.11 with a
# probe that starts `/bin/sh -c "sleep 0.1; echo done"' and calls
# `accept-process-output' with nil: -O2 segfaults (status 139), -O1
# answers; the same probe with an explicit process is fine at every level,
# which is why the process-tests never saw it.  The editor's own callers
# pass a process, but the primitive's nil form is Emacs's and is used by
# `shell-command`'s asynchronous arm once it waits for output.
build/schemacs/process.go: schemacs/process.scm
	@mkdir -p $(dir $@)
	$(GUILE) $(LOADPATH_FLAGS) -c '(compile-file "schemacs/process.scm" #:output-file "$@" #:optimization-level 1)'

# **intervals.scm is compiled at -O1 for a third Guile 3.0.11 bug.**  At
# the default level, compiling `intervals.scm` against this tree's
# `buffer.scm` dies in the CPS renumbering pass ("not found N" out of
# `language/cps/renumber.scm`) once its property accessors read the shared
# `buffer-text` (the interval tree's home, as in Emacs's `struct
# buffer_text`).  Levels 0 and 1 compile and run correctly; the crash is
# the compiler's, not the port's - a file that adds one ordinary
# procedure call inside `buffer-intervals` reproduces it on HEAD's
# compiler too.  See DEPARTURES.md's "make-indirect-buffer" section, and
# `bin/se`'s note on why a checkout auto-compiles at -O1 as well.
build/schemacs/intervals.go: schemacs/intervals.scm
	@mkdir -p $(dir $@)
	$(GUILE) $(LOADPATH_FLAGS) -c '(compile-file "schemacs/intervals.scm" #:output-file "$@" #:optimization-level 1)'

# The per-file prerequisites come from Guile's own dependency tool.  They are
# conservative -- a .go is rebuilt when any module it uses changes, not only
# when a macro did -- which is the safe direction to be wrong in.  The prelude
# is asked about too, so its .go is rebuilt when a module it imports changes.
build/deps.mk: $(MODULES) $(SCRIPTS) tools/mkdeps.scm
	@mkdir -p build
	@GUILE_LOAD_PATH=.:$(SHARED_SITE) $(GUILE) -q tools/mkdeps.scm $(MODULES) $(SCRIPTS) > $@

-include build/deps.mk

# --- installing -------------------------------------------------------------

# The old copy is cleared first: a module that has been renamed or deleted
# would otherwise linger beside the new one and still be found.
install: all
	install -d $(DESTDIR)$(SITEDIR) $(DESTDIR)$(CCACHEDIR) $(DESTDIR)$(BINDIR) $(DESTDIR)$(MAN1DIR)
	rm -rf $(DESTDIR)$(SITEDIR)/schemacs
	rm -rf $(DESTDIR)$(CCACHEDIR)/schemacs
	for f in $(SOURCES); do install -D -m 644 $$f $(DESTDIR)$(SITEDIR)/$$f; done
	cp -r build/schemacs $(DESTDIR)$(CCACHEDIR)/
	@# The tests' .go files are compiled (`make' checks them by compiling) but
	@# not shipped - see SOURCES. Removed from the COPY and not from build/, so
	@# that a later `make' has nothing to redo.
	find $(DESTDIR)$(CCACHEDIR) -name '*-tests.go' -delete
	install -m 755 bin/se $(DESTDIR)$(BINDIR)/se
	for f in $(MANPAGES); do install -D -m 644 $$f $(DESTDIR)$(MAN1DIR)/$$(basename $$f); done

# A local install is the same install as the system one, into ~/.local: sources
# and their .go files.  It used to carry sources only, on the theory that
# Guile would compile them into the user's own auto-compile cache on first
# load - but `se' passed `--no-auto-compile', so nothing ever compiled them
# and the editor ran interpreted; after a source-only reinstall it also
# printed "source file ... newer than compiled" for every module.  The .go
# files are copied AFTER the sources so their mtimes are newer, exactly as
# `install' does it.  (`cp -r' without -p stamps them with the current time,
# which is what makes that ordering matter.)
install-local: all
	install -d $(LOCALSITEDIR) $(LOCALCCACHEDIR) $(LOCALBINDIR) $(LOCALMAN1DIR)
	rm -rf $(LOCALSITEDIR)/schemacs
	rm -rf $(LOCALCCACHEDIR)/schemacs
	for f in $(SOURCES); do install -D -m 644 $$f $(LOCALSITEDIR)/$$f; done
	cp -r build/schemacs $(LOCALCCACHEDIR)/
	@# The tests' .go files are compiled (`make' checks them by compiling) but
	@# not shipped - see SOURCES. Removed from the COPY and not from build/, so
	@# that a later `make' has nothing to redo.
	find $(LOCALCCACHEDIR) -name '*-tests.go' -delete
	install -m 755 bin/se $(LOCALBINDIR)/se
	cd $(LOCALBINDIR) ; ln -sfn se schemacs
	for f in $(MANPAGES); do install -D -m 644 $$f $(LOCALMAN1DIR)/$$(basename $$f); done

# --- Omarchy desktop integration ---------------------------------------------
# ITS OWN TARGET, AND NOT PART OF `install'.  These are two drop-ins in this
# USER'S desktop configuration, not part of the package: a system `make install'
# may run as another user (or as root, whose HOME is not the desktop's), and a
# machine that does not run Omarchy has nothing to install.  So the package
# install never writes them, and `make uninstall' never removes them.
#
# What is written, by `omarchy-install-hooks' itself (the same code `M-x
# omarchy-install-hooks' runs):
#
#   $(OMARCHY_HOOKS)/theme-set.d/50-emacs   calls `omarchy-apply-theme'
#   $(OMARCHY_HOOKS)/font-set.d/50-emacs    calls `omarchy-apply-font'
#
# Omarchy runs every non-`.sample' file in those directories after a theme or
# font change.  The scripts find every live schemacs back door (`repl -l'), so
# they work whichever editor is in front; `SCHEMACS_INSTANCE' narrows them to
# one.  They need the shared `repl' client on PATH - the command says so.
#
# XDG_CONFIG_HOME is honoured the way the editor honours it; override
# OMARCHY_HOOKS to put them elsewhere.
OMARCHY_HOOKS ?= $(if $(XDG_CONFIG_HOME),$(XDG_CONFIG_HOME),$(HOME)/.config)/omarchy/hooks

install-omarchy-hooks:
	@GUILE_WARN_DEPRECATED=no $(GUILE) $(LOADPATH_FLAGS) -c '(begin (import (schemacs external omarchy omarchy)) (parameterize ((*omarchy-hooks-directory* "$(OMARCHY_HOOKS)")) (for-each (lambda (p) (display p) (newline)) (omarchy-install-hooks))))'

# uninstall removes what install put there: the site tree, its ccache, the
# launcher, and the manual page.  It does NOT touch the auto-compile cache,
# which belongs to whoever
# RAN the shell -- and under sudo, $HOME and $XDG_CACHE_HOME are root's, not
# theirs, so it could not find it if it tried.  Entries left behind are keyed by
# the installed source path; they are harmless (Guile recompiles when the source
# is newer) but a user who wants them gone can remove
# $(CACHEHOME)/guile/ccache/*/usr/share/guile/site/$(EFFVER) themselves.
uninstall:
	rm -rf $(DESTDIR)$(SITEDIR)/schemacs
	rm -rf $(DESTDIR)$(CCACHEDIR)/schemacs
	rm -f  $(DESTDIR)$(BINDIR)/se
	for f in $(MANPAGES); do rm -f $(DESTDIR)$(MAN1DIR)/$$(basename $$f); done

# A local install ships its own .go files now, so the site ccache is removed
# with the sources.  The user's auto-compile cache is still keyed by the
# installed source path -- entries there are left by any earlier source-only
# install, and they are ours to remove too.  (Guarded: an empty LOCALSITEDIR
# would otherwise make the pattern match every cached tree.)
uninstall-local:
	rm -rf $(LOCALSITEDIR)/schemacs
	rm -rf $(LOCALCCACHEDIR)/schemacs
	rm -f  $(LOCALBINDIR)/se
	for f in $(MANPAGES); do rm -f $(LOCALMAN1DIR)/$$(basename $$f); done
	@if [ -n "$(LOCALSITEDIR)" ]; then \
	   rm -rf $(CACHEHOME)/guile/ccache/*$(LOCALSITEDIR); \
	 fi
	@if [ -n "$(LOCALBINDIR)" ]; then \
	   rm -rf $(CACHEHOME)/guile/ccache/*$(LOCALBINDIR); \
	 fi

# --- housekeeping -----------------------------------------------------------

test:
	$(MAKE) -C test-suite engine
	$(MAKE) -C test-suite editor

clean:
	rm -rf build

# Guile's auto-compile cache is keyed by the source path and version; a stale
# entry there is what makes an edit appear not to take effect.  (`make clean'
# does not touch it: it is not ours.)
clean-cache:
	rm -rf $(CACHEHOME)/guile/ccache/*$(CURDIR)

# For a package: the directories Guile itself reports.  `make install
# DESTDIR=$(pkgdir) PREFIX=/usr' lands in exactly these.
where:
	@echo "sitedir    $(GUILE_SITEDIR)"
	@echo "ccachedir  $(GUILE_CCACHEDIR)"

.PHONY: all install install-local uninstall uninstall-local test clean clean-cache where
