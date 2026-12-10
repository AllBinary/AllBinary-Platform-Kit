#!/usr/bin/env bash

# Own converter and runtime (2026-12): the Kit files now come from the Kit converter's own XSL (converter/kit),
# not from the Goose output translated as said below, and the runtime class files in workkit J2SEForKitLibraryKitM are
# Kit source (the Goose route that first made them is retired: planned_language_build/kit/retired_goose_route).
# Checks the Kit (kitlang) files the Kit converter generated. The files were once the Goose converter's output translated to Kit,
# so a project is one program like Goose: the runtime (allbinary_kit.h, allbinary_java.kit and the class files), the Kit
# of the dependencies (META-INF/kit/src of their jars) and this project are one tree (KitProgramGenerator reads the
# folders in that order, a later file replacing an earlier one of the same path, as a cp -R of them would; nothing is
# copied or deleted) and KitProgramGenerator writes jprogram.kit (include "allbinary_kit.h", class id constants, every
# file, method dispatchers, field accessors, jisa, jclassname, the entry main running every static initializer, and stubs
# for members of classes of dependencies Maven does not add, which are reported). The check:
# - KitProgramGenerator: a missing class, an unresolved member (method, field, inherited or unqualified name), a function
#   no file and no runtime header defines, or a function defined twice fails,
# - kitc (the Kit compiler, built in WSL Ubuntu by planned_language_build/kit/install_kitc_wsl.sh) parses and type checks
#   the program (an unknown name, a wrong argument count, a Bool where an Int64 is wanted ... fail), writes C and compiles
#   and links it with gcc (an incompatible pointer, an implicit or undefined function fails),
# - the program runs: every static initializer (an exception nothing caught or a runtime error fails). Tier 3 (-clinits):
#   every static initializer of the program runs in class order; one that leaves a Java exception is reported ("Kit static
#   initializer X left exception E") and reset, and the final "Kit static initializers run: N (K left an exception)" line
#   is required (kitc.log); a kitc/gcc error, a runtime error or a nonzero exit fails.
# kitc and the program run in WSL (wsl.exe -d Ubuntu-26.04, kit_wsl_check.sh); the generator runs here (Windows Java).
# This project's sources are written to <output>/src.
# Arguments: source_dir output_dir object_dir dependency_dir runtime_dir compiler "flags" artifactId fail_on_error

set -uo pipefail

export PATH="/usr/local/bin:/usr/bin:/bin:$PATH"
export LC_ALL=C

source_dir="$(cygpath -u "$1")"
output_dir="$(cygpath -u "$2")"
object_dir="$(cygpath -u "$3")"
dependency_dir="$(cygpath -u "$4")"
runtime_dir="$(cygpath -u "$5")"
# The kitc executable inside WSL (a Linux path, used as it is)
compiler="$6"
read -r -a compiler_flags <<< "$7"
artifact="$8"
fail_on_error="${9:-true}"
generator="G:/mnt/bc/mydev/work/allbinary_src/JavaAsXmlToLanguageLibraryM/src/main/java/org/allbinary/converter/kit/KitProgramGenerator.java"
wsl_check="/mnt/g/mnt/bc/mydev/work/allbinary_src/JavaAsXmlToLanguageLibraryM/planned_language_build/kit/kit_wsl_check.sh"
wsl="/cygdrive/c/Windows/System32/wsl.exe"
distribution="${KIT_WSL_DISTRIBUTION:-Ubuntu-26.04}"

if [ ! -d "$source_dir" ]; then
    echo "No Kit sources: $source_dir"
    exit 0
fi

mkdir -p "$output_dir/src" "$output_dir/modules/$artifact" "$object_dir"
cp -R "$source_dir/." "$output_dir/src/"
# The sources again under modules/<artifactId>: all dependency jars are unpacked into one folder, so a class two modules
# have (a platform variant and its No*/Null*/None* stub) is only told apart there
cp -R "$source_dir/." "$output_dir/modules/$artifact/"
echo "Kit files: $(find "$source_dir" -type f -name '*.kit' | wc -l)"

# The folders of the program in order (a later folder's file replaces an earlier one's of the same path)
folders=("$(cygpath -m "$runtime_dir")")
if [ -d "$dependency_dir/src" ]; then
    folders+=("$(cygpath -m "$dependency_dir/src")")
fi
# A file more dependency modules have: the one of a module that is not a No*/Null*/None* stub, else the one with more
# functions (a superset satisfies code written against the smaller one), as for Goose
if [ -d "$dependency_dir/modules" ]; then
    perl -e '
        use strict;
        my ($modules, $list, $modules_windows) = @ARGV;
        open(LIST, ">", $list) or die "can not write $list";
        my %candidates;
        opendir(my $dir, $modules) or exit 0;
        my @names = sort grep { !/^\./ && -d "$modules/$_" } readdir($dir);
        closedir($dir);
        for my $module (@names) {
            my @stack = ("");
            while (@stack) {
                my $relative = shift @stack;
                my $path = $relative eq "" ? "$modules/$module" : "$modules/$module/$relative";
                if (-d $path) {
                    opendir(my $sub, $path) or next;
                    push @stack, map { $relative eq "" ? $_ : "$relative/$_" } grep { !/^\./ } readdir($sub);
                    closedir($sub);
                } elsif ($relative =~ /\.kit$/) {
                    push @{$candidates{$relative}}, $module;
                }
            }
        }
        sub stub { return $_[0] =~ /^(No|Null|None)[A-Z]/ ? 1 : 0; }
        sub members {
            my ($file) = @_;
            open(my $in, "<", $file) or return 0;
            my $count = 0;
            while (my $line = <$in>) { $count++ if $line =~ /^function /; }
            close($in);
            return $count;
        }
        for my $relative (sort keys %candidates) {
            my @list = @{$candidates{$relative}};
            next if @list < 2;
            my $best = $list[0];
            for my $module (@list[1..$#list]) {
                my ($a, $b) = (stub($best), stub($module));
                if ($a != $b) {
                    $best = $module if $a;
                } elsif (members("$modules/$module/$relative") > members("$modules/$best/$relative")) {
                    $best = $module;
                }
            }
            print "Kit duplicate file $relative: using $best (of @list)\n";
            print LIST "$relative\t$modules_windows/$best/$relative\n";
        }
        close(LIST);
    ' "$dependency_dir/modules" "$object_dir/duplicates.txt" "$(cygpath -m "$dependency_dir/modules")"
    folders+=("-filelist=$(cygpath -m "$object_dir/duplicates.txt")")
fi
folders+=("$(cygpath -m "$source_dir")")

generated="$(java -Xmx2g "$generator" "-program=$(cygpath -m "$object_dir/jprogram.kit")" -clinits "${folders[@]}")" || { echo "$generated"; exit 1; }
echo "$generated" | grep -v '^Kit program: same name interface'
cp "$runtime_dir/allbinary_kit.h" "$object_dir/allbinary_kit.h"
# The classes the program has, so an optional dependency adder adds only classes no file defines
grep -h -o -E "^// j(class|interface) [A-Za-z0-9_]+" "$object_dir/jprogram.kit" | sed 's/^.* //' | sort -u > "$object_dir/defined.txt"

# kitc and the run in WSL: the object dir as a WSL path (G:/x -> /mnt/g/x)
windows_object_dir="$(cygpath -m "$object_dir")"
drive="$(echo "${windows_object_dir:0:1}" | tr 'A-Z' 'a-z')"
wsl_object_dir="/mnt/$drive${windows_object_dir:2}"
# A bounded wait: a WSL that stops answering (its VM restarted) fails the module instead of blocking the build
timeout "${KIT_WSL_TIMEOUT:-900}" "$wsl" -d "$distribution" -- bash "$wsl_check" "$wsl_object_dir" "$artifact" "$compiler" "${compiler_flags[@]}" > "$object_dir/wsl.out" 2>&1
status=$?
tr -d '\000' < "$object_dir/wsl.out" | grep -v -i -E 'hyper-v|mirrored|dns tunn|^wsl:|Falling back to NAT'
errors=0
if [ "$status" != "0" ]; then
    errors=$((errors + 1))
fi
# A class no file of the program defines (an optional dependency of a dependency or a Java library class the runtime
# does not have), a member the program does not have, or a function defined twice: the module fails, so the dependency is
# added or the converter is fixed
stubbed="$(echo "$generated" | grep -c -E '^Kit (missing class|unresolved|duplicate):')"
errors=$((errors + stubbed))
if [ "$errors" = "0" ]; then
    echo "Kit compiled: $artifact"
    exit 0
fi
echo "Kit errors: $errors (kitc/run exit $status)"
echo "Kit build failed: $artifact" >&2
if [ "$fail_on_error" = "true" ]; then
    exit 1
fi
exit 0
