# glob 与子 shell 隔离
prefix=/tmp/moonshell_fixture_glob
: > "${prefix}a"
: > "${prefix}b"
echo "${prefix}"*
X=parent
(X=child; echo "$X")
echo "$X"
rm -f "${prefix}"*
