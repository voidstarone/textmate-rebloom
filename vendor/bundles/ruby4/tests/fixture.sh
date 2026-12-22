#!/bin/bash
# Makes $1/{project,origin.git,sub.git}, always the same
set -e
R=$1; mkdir -p "$R/home"; cd "$R"
export HOME=$R/home GIT_CONFIG_NOSYSTEM=1 TZ=UTC
git config --global user.name "Zoë Ünal"; git config --global user.email zoe@example.com; git config --global init.defaultBranch master
git config --global protocol.file.allow always; git config --global advice.detachedHead false
n=0; c() { n=$((n+1)); export GIT_AUTHOR_DATE="2020-01-$(printf %02d $n)T10:00:00+0000" GIT_COMMITTER_DATE="2020-01-$(printf %02d $n)T10:00:00+0000"; git commit -q "$@"; }
git init -q --bare origin.git
git init -q s; (cd s; echo sub > sub.txt; git add .; GIT_AUTHOR_DATE=2020-01-01T00:00:00Z GIT_COMMITTER_DATE=2020-01-01T00:00:00Z git commit -qm "Sub first"); git clone -q --bare s sub.git; rm -rf s
git init -q project; cd project; git remote add origin ../origin.git
printf 'one\ntwo <b>&amp;\n\tthree  spaces\nfour “quoted”\n' > a.txt; printf 'caf\351 latin-1\nplain\n' > latin1.txt; mkdir "dir é"; echo 日本語 > "dir é/naïve file.txt"; echo '$x' > "we\$ird 'n\"ame.txt"
git add .; c -m "Första commit: “smart” <tags> & café"
printf 'one\nTWO  \nthree\nfour “quoted”\nfive\n' > a.txt; printf 'caf\351 latin-1\nna\357ve\n' > latin1.txt; git add .; c -m $'Change a, b | c $HOME\n\nBody line with ünïcode\n\n- bullet'
git push -q -u origin master 2>/dev/null
git checkout -q -b feature/ünicode; echo feat > feat.txt; git add .; c -m "Feature wörk"; git push -q -u origin feature/ünicode 2>/dev/null
git checkout -q -b conflict master; printf 'ONE conflict\n' > a.txt; git add .; c -m "Conflicting"
git checkout -q master; git tag v1.0
git submodule add -q ../sub.git mod 2>/dev/null; c -m "Add submodule"
echo six >> a.txt; git add .; c -m "fixup! six"
# upstream gets a commit that we don't have
git clone -q ../origin.git ../up 2>/dev/null; (cd ../up; echo up > up.txt; git add .; GIT_AUTHOR_DATE=2020-02-01T00:00:00Z GIT_COMMITTER_DATE=2020-02-01T00:00:00Z git commit -qm "Upstream ändring"; git push -q 2>/dev/null); rm -rf ../up
