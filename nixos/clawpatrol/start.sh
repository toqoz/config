# Start the gateway with the dashboard password kept beside its database.
#
# Without a password the first visitor to the dashboard would choose one, and
# agents can reach the dashboard too. It is applied on every start, so a crash
# during the first run cannot leave the dashboard open, and replacing the file
# and restarting the service changes it.
password_file=$STATE_DIRECTORY/dashboard-password

if [ ! -s "$password_file" ]; then
  head -c 24 /dev/urandom | base64 -w0 | tr '+/' '-_' >"$password_file.new"
  mv "$password_file.new" "$password_file"
fi

exec @clawpatrol@ gateway --set-dashboard-password "$(<"$password_file")" @config@
