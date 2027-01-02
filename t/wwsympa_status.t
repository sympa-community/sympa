# -*- indent-tabs-mode: nil; -*-
# vim:ft=perl:et:sw=4

use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;

use lib "$Bin/stub", "$Bin/../src/lib";
use Conf;
use Sympa::DatabaseManager;

plan skip_all => 'DBD::SQLite required' unless eval { require DBD::SQLite };

my $source = abs_path("$Bin/..");
my $cgi    = "$source/src/cgi/wwsympa.fcgi";
my $dir    = tempdir(CLEANUP => 1);
chdir $dir or die "chdir $dir: $!";

make_path
    qw(t/tmp/etc/web_tt2 t/tmp/list_data t/tmp/spool t/tmp/static_content/css);
symlink "$source/default", 'default' or die "symlink default: $!";
# The web template symlink is normally created during installation.
symlink "$source/default/mail_tt2/report.tt2", 't/tmp/etc/web_tt2/report.tt2'
    or die "symlink report.tt2: $!";

local $ENV{'SYMPA_CONFIG'}    = "$dir/t/tmp/etc/sympa.conf";
local $ENV{'SYMPA_WWSCONFIG'} = "$dir/t/tmp/etc/wwsympa.conf";
local $ENV{'SYMPALIB'}        = "$source/t/stub:$source/src/lib";
open my $conf, '>', $ENV{'SYMPA_CONFIG'} or die "open sympa.conf: $!";
print {$conf} "home $dir\n";
print {$conf} <<'CONF';
domain example.org
listmaster listmaster@example.org
wwsympa_url https://lists.example.org
db_type SQLite
db_name t/tmp/sympa.sqlite
shared_feature off
lang en
CONF
close $conf or die "close sympa.conf: $!";

Conf::load() or BAIL_OUT('Cannot load the test configuration');
{
    no warnings 'redefine';
    local *Sympa::send_notify_to_listmaster = sub {1};
    local Sympa::Log->instance->{level} = -1;
    Sympa::DatabaseManager::probe_db()
        or BAIL_OUT('Cannot initialize the temporary SQLite database');
}

foreach my $case (
    ['/',                    200, 'text/html', qr/<!-- main\.tt2 -->/],
    ['/no-such-action',      404, 'text/html', qr/Unknown action/i],
    ['/d_read',              404, 'text/html', qr/Unknown action/i],
    ['/help/no-such-topic',  404, 'text/html'],
    ['/ajax/no-such-action', 404, 'text/html'],
    ['/rss/no-such-action',  404, 'application/rss+xml'],
) {
    my ($path, $expected, $type, $body_pattern) = @$case;
    local @ENV{
        qw(REQUEST_METHOD SERVER_PROTOCOL SERVER_NAME SERVER_PORT
            HTTP_HOST SCRIPT_NAME PATH_INFO REQUEST_URI QUERY_STRING REMOTE_ADDR
            HTTPS HTTP_ACCEPT_LANGUAGE)
        }
        = (
        'GET', 'HTTP/1.1', 'lists.example.org', '443',
        'lists.example.org', '', $path, $path, '', '127.0.0.1', 'on', 'en'
        );
    delete local @ENV{qw(HTTP_COOKIE FCGI_SOCKET_PATH)};

    open my $output, '-|', $^X, $cgi or die "start WWSympa: $!";
    my $response = do { local $/; <$output> }
        // '';
    ok close($output), "WWSympa exits successfully for $path";
    my ($headers, $body) = split /\r?\n\r?\n/, $response, 2;
    like $headers // '', qr/^Content-Type:[ \t]*\Q$type\E\b/mi,
        "$path returns $type";
    my @status = ($headers // '') =~ /^Status:\s*(\d{3})\b/mg;
    is_deeply \@status, $expected == 200 ? [] : [$expected],
        "$path HTTP status";

    if ($body_pattern) {
        like $body // '', $body_pattern, "$path renders the expected page";
    }
}

chdir $source or die "chdir $source: $!";
done_testing();
