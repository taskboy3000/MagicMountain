use Modern::Perl;
use Test::More;
use File::Temp qw(tempdir);
use File::Slurp qw(write_file);
use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestEnv;

use Mojo::UserAgent;
use MagicMountain::Model::Account;
use MagicMountain::Model::Character;
use MagicMountain::Model::Season;

# P1.3 fence: a bot session tagged with a bot-window epoch must not be able
# to act on the daemon once that window has rolled over. The force-close
# paths (deadline timer, watchdog) reap the bot process, but a request
# already in flight — or a session left over from a wedged run — must still
# be rejected server-side. Bots logging in outside any window (the manual
# bot-turn path) and human players are unaffected.

my $dataDir = tempdir(CLEANUP => 1);
$ENV{MM_DATA_DIR} = $dataDir;

my $svc_token = 'fence-test-token';
write_file("$dataDir/magic_mountain.yml",
    "---\nbots:\n  count: 1\n  profiles:\n    - id: greed_desperate\nbot_service_token: $svc_token\n");
$ENV{MM_CFG_FILE}          = "$dataDir/magic_mountain.yml";
$ENV{MM_SKIP_SEASON_CHECK} = 1;

MagicMountain::Model::Season->new(file => "$dataDir/seasons.json")
    ->create(
        id            => 's1',
        label         => 'Fence Season',
        status        => 'active',
        day           => 3,
        length        => 30,
        faction_state => {},
    )->save;

my $accts = MagicMountain::Model::Account->new(file => "$dataDir/accounts.json");
my $bot_a  = $accts->create(username => 'bot-greed_desperate-001');
$bot_a->save;
my $human_a = $accts->create(username => 'player');
$human_a->save;

my $chars = MagicMountain::Model::Character->new(file => "$dataDir/characters.json");
$chars->create(
    name              => 'bot-greed_desperate-001',
    account_id        => $bot_a->getCol('id'),
    season_id         => 's1',
    score             => 0,
    scrap             => 0,
    action_points     => 15,
    action_points_max => 15,
    is_bot            => 1,
    bot_profile_id    => 'greed_desperate',
    faction_sales     => {},
    standing          => {},
    faction_snubs     => {},
)->save;
$chars->create(
    name              => 'player',
    account_id        => $human_a->getCol('id'),
    season_id         => 's1',
    score             => 42,
    scrap             => 10,
    action_points     => 5,
    action_points_max => 15,
    is_bot            => 0,
)->save;

MagicMountain::Model::Account->new(file => "$dataDir/sessions.json")->save;

my $t   = TestEnv->create_app;
my $app = $t->app;
$app->config->{bot_service_token} = $svc_token;

my $maint = $app->maintenance;

# Each client gets its own UA (and thus its own cookie jar / session), the
# same way the real bot-turn subprocess does.
sub client_ua {
    my $ua = Mojo::UserAgent->new;
    $ua->server->app($app);
    $ua->server->url;
    my $base = $ua->server->url->to_string;
    $base =~ s|/$||;
    return ($ua, $base);
}

my ($bot_ua, $bot_base)   = client_ua();
my ($human_ua, $human_base) = client_ua();

sub bot_login {
    my ($base, $name) = @_;
    $name //= 'bot-greed_desperate-001';
    my $tx = $bot_ua->build_tx(POST => "$base/sessions");
    $tx->req->headers->accept('application/json');
    $tx->req->headers->content_type('application/json');
    $tx->req->body(Mojo::JSON::encode_json({ displayName => $name }));
    $tx->req->headers->header('X-Bot-Service-Token' => $svc_token);
    $tx = $bot_ua->start($tx);
    my $json = $tx->res->json;
    return ($json && $json->{ok}) ? $json->{csrf_token} : undef;
}

sub write_toggle {
    my ($base, $csrf) = @_;
    my $tx = $bot_ua->build_tx(POST => "$base/nav/toggle");
    $tx->req->headers->accept('application/json');
    $tx->req->headers->content_type('application/json');
    $tx->req->body(Mojo::JSON::encode_json({ key => 'mute' }));
    $tx->req->headers->header('X-CSRF-Token' => $csrf // '');
    return $bot_ua->start($tx)->res->code;
}

sub human_login {
    my $tx = $human_ua->build_tx(POST => "$human_base/sessions");
    $tx->req->headers->accept('application/json');
    $tx->req->headers->content_type('application/json');
    $tx->req->body(Mojo::JSON::encode_json({ displayName => 'player' }));
    $tx = $human_ua->start($tx);
    my $json = $tx->res->json;
    return ($json && $json->{ok}) ? $json->{csrf_token} : undef;
}

sub human_write {
    my ($csrf) = @_;
    my $tx = $human_ua->build_tx(POST => "$human_base/nav/toggle");
    $tx->req->headers->accept('application/json');
    $tx->req->headers->content_type('application/json');
    $tx->req->body(Mojo::JSON::encode_json({ key => 'mute' }));
    $tx->req->headers->header('X-CSRF-Token' => $csrf // '');
    return $human_ua->start($tx)->res->code;
}

subtest 'bot session acts inside its window' => sub {
    $maint->mark_bot_window_open;
    ok $maint->bot_window_opened_at, 'window epoch recorded';

    my $csrf = bot_login($bot_base);
    ok $csrf, 'bot logged in with service token' or return;
    is write_toggle($bot_base, $csrf), 200, 'bot write accepted during its window';
};

subtest 'stale bot session rejected after the window rolls over (P1.3)' => sub {
    # Production close path (watchdog force-close): rollover resets the epoch.
    $maint->force_close_window('test: window rollover');
    is $maint->bot_window_opened_at, 0, 'epoch cleared by rollover';

    # Same session cookie, new request: the tagged epoch no longer matches.
    is write_toggle($bot_base, ''), 503,
        'stale bot session fenced with 503 after rollover';
};

subtest 'bot re-login outside any window starts a fresh epoch' => sub {
    my $csrf = bot_login($bot_base);
    ok $csrf, 'bot re-logged in with window closed (manual bot-turn path)'
        or return;
    is write_toggle($bot_base, $csrf), 200,
        'fresh-epoch bot write accepted (no stale tag)';
};

subtest 'human writes unaffected by the bot fence' => sub {
    my $csrf = human_login();
    ok $csrf, 'human logged in' or return;
    is human_write($csrf), 200, 'human toggle accepted, no window';
    $maint->mark_bot_window_open;
    is human_write($csrf), 200, 'human toggle accepted during a bot window';
    $maint->force_close_window('cleanup');
};

done_testing;