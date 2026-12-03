#!/bin/bash

die(){
    echo -e "$1";
    exit 1;
}

NOW=$(date "+%Y-%m-%d.%H:%M:%S")

SSOURCE=$(readlink -f "${BASH_SOURCE[0]}")
SDIR=$(dirname "${SSOURCE}")
WDIR="${SDIR}/web_server"
DATADIR="${WDIR}/data";
CDIR="${WDIR}/certs"

LCERT="${CDIR}/shse-cert.pem"
CFILE="${NOW}_shse-cert.pem"
NCERT="${CDIR}/${CFILE}"

KFILE="${NOW}_shse-key.pem"
NKEY="${CDIR}/${KFILE}"
LKEY="${CDIR}/shse-key.pem"

CONF="${CDIR}/shse-cert.conf"

if [ "`whoami`" != "root" ] ; then
    echo "this tool must be run with sudo or as root"
    exit 1;
fi

if [ -e "${SDIR}/rampart/bin/rampart" ] ; then
    RAMPART="${SDIR}/rampart/bin/rampart"
fi

if [ "$RAMPART" != "" ]; then
    if [ ! -e $RAMPART ] ; then 
        die "$RAMPART does not exist";
    fi
else
    RAMPART=`which rampart`;
    if [ "$RAMPART" == "" ]; then
        die "Cannot find rampart executable\nYou can provide it by running with:\n  RAMPART='path/to/rampart' start-server.sh";
    fi
fi

RAMPARTDIR=$(dirname "${RAMPART}")

if [ ! -e $DATADIR ]; then
    mkdir $DATADIR
fi

if [ ! -e $CDIR ]; then
    mkdir $CDIR
fi

if [ ! -e ${LCERT} ] ; then
    echo "Creating self signed certificate and server key"

    # Made by rampart itself (rampart-crypto's gen_cert): no openssl needed.
    # Valid for ten years, for localhost and *.localhost.
    SHSE_NEWKEY="${NKEY}" SHSE_NEWCERT="${NCERT}" "$RAMPART" -c '
        var crypto = require("rampart-crypto"), u = rampart.utils;
        var res = crypto.gen_cert(
            "/C=US/ST=California/L=San Francisco/O=SHSE_SELF_SIGNED/OU=SHSE/emailAddress=shse@shse.none/CN=shse.none",
            { bits: 4096, days: 3650, subjectAltName: ["localhost", "*.localhost"] }
        );
        u.fprintf(process.env.SHSE_NEWKEY, "%s", res.key);
        u.chmod(process.env.SHSE_NEWKEY, "600");
        u.fprintf(process.env.SHSE_NEWCERT, "%s", res.cert);
    ' || die "could not create the certificate"
    [ -s "${NKEY}" ] && [ -s "${NCERT}" ] || die "could not create the certificate"

    ln -s "$CFILE" "$LCERT"
    ln -s "$KFILE" "$LKEY"
fi

id nobody &>/dev/null || {
    echo "User nobody does not exist on this machine"
    echo "Please add the user nobody or edit web_server/web_server_conf.js and provide another unprivileged user."
    echo "If providing another user, change file permissions to that user with \"chown -R uname .\"."
    die "Server Start Failed"
}

chown -R nobody ${WDIR} || {
    echo "could not change ownership of the current directory to \"nobody\"."
    die "Server Start Failed"
}

# The certificates too, when certs is a link to somewhere else (as in the docker
# image, where it is /data/certs): chown -R above does not follow the link, and
# the server, running as nobody, must be able to read the key to list, check
# and re-activate it from the Certificates page.
chown -R nobody "${CDIR}/." || {
    echo "could not change ownership of ${CDIR} to \"nobody\"."
    die "Server Start Failed"
}

echo "Starting web server"

#make sure texislockd is running (can fail if not in path)
$RAMPARTDIR/texislockd
$RAMPART ${WDIR}/web_server_conf.js "$@" || {
    die "Server Start Failed"
}
