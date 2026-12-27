package TestWorld;
use Modern::Perl;

# ── TestWorld — shared fixture builder (plan_test_bed_confidence.md 3.1) ──
#
# One call builds a complete web-test world: tempdir + season + account +
# character (+ optional shed items and rivals) + a booted app, optionally
# logged in with the CSRF token captured. It replaces the tempdir/login/
# fixture boilerplate that 40+ web tests hand-roll.
#
# Conventions honored (AGENTS.md):
#   - Fixtures are model-based in a tempdir — never write_file to *.json.
#     The builder is sugar over the existing model calls, not a new
#     persistence path.
#   - create() does not generate an ID: the account is saved BEFORE its
#     id is read for account_id (and the character likewise).
#   - The season fixture carries a non-empty faction_state (syndicate
#     influence 5) — a zero-influence world trips an uninitialized-leader
#     warning in the crier path.
#
# Usage:
#
#   use TestWorld;
#
#   my ($t, $w) = TestWorld->create(
#       username   => 'player',
#       char       => { ap => 20, ap_max => 20, onboarding => 15 },
#       shed_items => 1,
#   );
#   $t->post_ok('/prospecting/begin' => {'X-CSRF-Token' => $w->{csrf}})
#     ->status_is(200);
#
# Options (all optional):
#   username    string    account username AND character name (default 'player')
#   season      hashref   season columns merged over the defaults
#                         (day, length, label, faction_state,
#                         faction_climate, crier_message, ...); any
#                         season column can be set or overridden
#   char        hashref   { score => 0, scrap => 0, ap => 20, ap_max => 20,
#                           onboarding => 0, is_bot => 0,
#                           bot_profile_id, cols => { extra columns } }
#   shed_items  int       N shed items with the default profile below
#   shed        arrayref  explicit item column hashrefs, merged over the
#                         default profile (use for items with specific values)
#   rival       int       N rival characters ranked above the player
#                         (score 100, syndicate sales — makes the player
#                         pressable-faction-eligible for /pvp)
#   no_login    bool      skip the POST /sessions login (anonymous routes)
#   no_season   bool      skip the season fixture (tests season auto-creation)
#   no_char     bool      skip the character fixture (tests the fresh-
#                         character / onboarding path; account-only world)
#   bot_login   bool      log in with the X-Bot-Service-Token header
#                         (character should be is_bot => 1)
#   t2          bool      also build a second Test::Mojo against the same
#                         app (fresh cookie jar, Accept hook installed)
#
# Returns ($t, $world) where $world is:
#   { data_dir, csrf, chars, char, account, season, shed,
#     rivals => [ ... ], t2 => $t2 }
# (rivals/t2 only when requested; csrf is '' when no_login.)

use File::Temp qw(tempdir);
use Test::Mojo;
use TestEnv;

use MagicMountain::Model::Account;
use MagicMountain::Model::Character;
use MagicMountain::Model::Season;
use MagicMountain::Model::ShedItem;

# Default profile for shed_items / shed entries (thermal_box_001 is a real
# content artifact; estimates bracket the value). Per-item keys override.
my %DEFAULT_SHED_ITEM = (
    artifact_id         => 'thermal_box_001',
    original_value      => 20,
    decayed_value       => 20,
    condition           => 'fresh',
    days_in_shed        => 0,
    instability         => 0,
    stage               => 'stable',
    push_count          => 0,
    has_evolved         => 0,
    behaviors           => ['thermal'],
    estimated_value_min => 16,
    estimated_value_max => 24,
);

# A second Test::Mojo against an existing app (fresh cookie jar), with
# the Accept hook TestEnv installs — without it respond_to cannot
# negotiate the JSON clauses and routes answer 204 (see
# TestEnv::create_app). Used for multi-agent tests (bot + player,
# duplicate-name login, anonymous refusals).
sub mojo_on {
    my ($class, $app) = @_;
    my $t = Test::Mojo->new($app);
    $t->app->log->level('fatal');
    $t->ua->on(start => sub {
        my ($ua, $tx) = @_;
        my $ct = $tx->req->headers->content_type // '';
        $tx->req->headers->accept('application/json') if $ct eq 'application/json';
    });
    return $t;
}

sub create {
    my ($class, %opts) = @_;

    my $data_dir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $data_dir;

    # ── Season ─────────────────────────────────────────────────────────
    # no_season => 1 skips the season fixture (tests the season
    # auto-creation path, e.g. game_web pioneer). The caller's `season`
    # hashref is merged OVER the defaults, so any season column can be
    # set or overridden (day, length, label, faction_state,
    # faction_climate, crier_message, ...).
    my $season_cols = $opts{season} // {};
    my $seasons = MagicMountain::Model::Season->new(file => "$data_dir/seasons.json");
    my $season;
    if (!$opts{no_season}) {
        my %defaults = (
            id      => 's1',
            label   => 'Test',
            status  => 'active',
            day     => 1,
            length  => 30,
            faction_state => {
                syndicate => {
                    # Nonzero so the day-1 climate has a dominant faction
                    # (a zero-influence world trips an uninitialized-leader
                    # warning in the crier path).
                    influence => 5, artifacts_received => 0,
                    intake_by_trait => {}, daily_intake => 0,
                    days_since_purchase => 0, name => 'The Syndicate',
                },
            },
        );
        $season = $seasons->create(%defaults, %$season_cols);
        $season->save;
    }

    # ── Account + character ────────────────────────────────────────────
    my $username = $opts{username} // 'player';
    my $accts = MagicMountain::Model::Account->new(file => "$data_dir/accounts.json");
    my $account = $accts->create(username => $username);
    $account->save;    # save BEFORE reading the generated id (AGENTS.md)

    # no_char => 1 skips the character fixture (tests the fresh-character
    # / onboarding path where the login flow mints the character).
    my $char_opts = $opts{char} // {};
    my $chars = MagicMountain::Model::Character->new(file => "$data_dir/characters.json");
    my $character;
    if (!$opts{no_char}) {
        my $ap = $char_opts->{ap} // 20;
        $character = $chars->create(
            name              => $username,
            account_id        => $account->getCol('id'),
            season_id         => 's1',
            score             => $char_opts->{score} // 0,
            scrap             => $char_opts->{scrap} // 0,
            action_points     => $ap,
            action_points_max => $char_opts->{ap_max} // $ap,
            is_bot            => $char_opts->{is_bot} // 0,
            onboarding        => $char_opts->{onboarding} // 0,
            %{ $char_opts->{cols} // {} },
        );
        $character->setCol('bot_profile_id', $char_opts->{bot_profile_id})
            if defined $char_opts->{bot_profile_id};
        $character->save;
    }

    # ── Optional rivals (ranked above the player) ──────────────────────
    my @rivals;
    if (my $n = $opts{rival}) {
        for my $i (1 .. $n) {
            my $name = $i == 1 ? 'rival' : "rival$i";
            my $r_acct = $accts->create(username => $name);
            $r_acct->save;
            my $r_char = $chars->create(
                name          => $name,
                account_id    => $r_acct->getCol('id'),
                season_id     => 's1',
                score         => 100,
                scrap         => 0,
                faction_sales => { syndicate => 1 },
            );
            $r_char->save;
            push @rivals, $r_char;
        }
    }

    # ── Optional shed items ────────────────────────────────────────────
    # Shed items hang off the character, so they require one (no_char
    # worlds are account-only and carry no shed).
    my $shed = MagicMountain::Model::ShedItem->new(file => "$data_dir/shed.json");
    my @shed_items;
    if ($character) {
        my @profiles;
        push @profiles, { %DEFAULT_SHED_ITEM } for 1 .. ($opts{shed_items} // 0);
        push @profiles, @{ $opts{shed} // [] };
        for my $profile (@profiles) {
            my $item = $shed->create(
                char_id => $character->getCol('id'),
                %DEFAULT_SHED_ITEM,
                %$profile,
            );
            $item->save;
            push @shed_items, $item;
        }
    }

    # ── Boot the app against the seeded data dir ───────────────────────
    my $t = TestEnv->create_app;
    $t->app->log->level('fatal');

    # ── Optional login ─────────────────────────────────────────────────
    my $csrf = '';
    if (!$opts{no_login}) {
        my $headers = $opts{bot_login}
            ? { 'X-Bot-Service-Token' => $t->app->config->{bot_service_token} // '' }
            : {};
        $t->post_ok('/sessions' => $headers => json => { displayName => $username })
            ->status_is(200);
        $csrf = $t->tx->res->json->{csrf_token} // '';
    }

    # Optional second agent against the SAME app (fresh cookie jar). The
    # Accept hook matters: without it respond_to cannot negotiate the JSON
    # clauses and routes answer 204 (see TestEnv::create_app).
    my $t2;
    if ($opts{t2}) {
        $t2 = $class->mojo_on($t->app);
    }

    my $world = {
        data_dir => $data_dir,
        csrf     => $csrf,
        chars    => $chars,
        char     => $character,
        account  => $account,
        season   => $season,
        shed     => $shed,
        ($t2 ? (t2 => $t2) : ()),
        (@rivals ? (rivals => \@rivals) : ()),
    };

    return ($t, $world);
}

1;