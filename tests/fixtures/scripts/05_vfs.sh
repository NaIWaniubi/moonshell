# 虚拟文件系统内建：mkdir/touch/cat/ls/rm/test
mkdir /tmp/moonshell_fixture_vfs
touch /tmp/moonshell_fixture_vfs/a.txt
echo one > /tmp/moonshell_fixture_vfs/a.txt
echo two >> /tmp/moonshell_fixture_vfs/a.txt
ls /tmp/moonshell_fixture_vfs
cat /tmp/moonshell_fixture_vfs/a.txt
rm /tmp/moonshell_fixture_vfs/a.txt
test -e /tmp/moonshell_fixture_vfs/a.txt
echo "exists=$?"
rm -rf /tmp/moonshell_fixture_vfs
