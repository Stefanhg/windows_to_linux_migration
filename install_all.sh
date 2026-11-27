

bash tweaks.sh
bash alternatives.sh
setup_status=$?
bash scripts/zyxel-ipv6-fix-generic.sh || echo "Local IPv6 gateway check failed." >&2
wine_status=0
sh scripts/wine-exe.sh || wine_status=$?
if [ "$setup_status" -ne 0 ]; then
    exit "$setup_status"
fi
exit "$wine_status"
