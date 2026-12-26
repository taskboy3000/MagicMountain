use Modern::Perl;
use Test::More;

use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestEnv;

use Test::Mojo;
use File::Temp qw(tempdir);

use MagicMountain::Model::Account;
use MagicMountain::Model::Character;
use MagicMountain::Model::Season;
use MagicMountain::Model::ShedItem;

# ── Response-shape golden tests (plan_test_bed_confidence.md item 2.2) ──
#
# The top-level key sets of /game and the fragment endpoints are a client
# contract. public/js/game.js and MagicMountain::Bot::* read these
# responses by key name; a refactor that drops or renames a key leaves the
# client field undef — a silent break. This file pins each endpoint's
# top-level key set as a golden so CI fails the moment a documented
# top-level key is dropped or renamed (plan 2.2 done-when).
#
# Scope: the plan names /game plus the fragment endpoints under
# Controller::{Home,Shed,Skills,Idle,Crier,Factions,Reference,Account,
# Result}. The activity views (/prospecting, /market) are included too:
# their top-level keys are the JS tab payloads, and the 204-while-idle
# answer is part of the same contract (game.js treats 204 as "empty tab").
#
# Two nested goldens ride along because specific client contracts depend
# on them (each is documented at its assertion):
#   - /game player + season subkeys — the JS status strip
#     (populateStatusStrip) and Bot::Routine read them by name;
#   - /shed item subkeys — the bot sell/pawn policies read raw
#     decayed_value/original_value/banned/id off the JSON (TUNING.md:
#     "Bots read the raw decayed_value off /shed instead").
#
# _self.actions is a SEPARATE contract, pinned in t/contract_actions.t
# (item 2.1); this file only pins that the _self key is present.
#
# Conditional /game keys: season_recap appears only when the player has
# records for an archived season (SeasonManager::ensure_season);
# show_orientation only for a first-time human player. The fresh-player
# golden below includes show_orientation and excludes season_recap.
#
# Doc note (plan follow-up F5): no doc currently describes these response
# shapes — the old GAME_ARCHITECTURE.md §13.4 went away with the
# ARCHITECTURE.md split. This file is the source of truth for the
# top-level key sets until the docs catch up.

# ── World setup ────────────────────────────────────────────────────────
# Model-based fixture in a tempdir (AGENTS.md test conventions), following
# the setup_world pattern of t/contract_actions.t. Subtests needing a
# different world get their own.
sub setup_world {
    my (%opts) = @_;

    my $dataDir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $dataDir;

    MagicMountain::Model::Season->new(file => "$dataDir/seasons.json")
        ->create(
            id => 's1', label => 'Test', status => 'active',
            day => 1, length => 30,
            faction_state => {
                syndicate => {
                    # Nonzero so the day-1 climate has a dominant faction
                    # (a zero-influence world trips an uninitialized-leader
                    # warning in the crier path — same fixture note as
                    # t/gameplay_invariants.t).
                    influence => 5, artifacts_received => 0,
                    intake_by_trait => {}, daily_intake => 0,
                    days_since_purchase => 0, name => 'The Syndicate',
                },
            },
        )->save;

    my $accts = MagicMountain::Model::Account->new(file => "$dataDir/accounts.json");
    my $acct  = $accts->create(username => $opts{username} // 'player');
    $acct->save;

    my $chars = MagicMountain::Model::Character->new(file => "$dataDir/characters.json");
    my $char  = $chars->create(
        name              => $opts{username} // 'player',
        account_id        => $acct->getCol('id'),
        season_id         => 's1',
        score             => 0,
        scrap             => 0,
        action_points     => 20,
        action_points_max => 20,
        onboarding        => 15,    # all onboarding bits seen → no notices
    );
    $char->save;

    if ($opts{shed_items}) {
        my $shed = MagicMountain::Model::ShedItem->new(file => "$dataDir/shed.json");
        for my $i (1 .. $opts{shed_items}) {
            $shed->create(
                char_id => $char->getCol('id'), artifact_id => 'test_cog',
                original_value => 10, decayed_value => 10,
                condition      => 'fresh', days_in_shed => 0,
                instability    => 0, stage => 'stable', push_count => 0,
                has_evolved    => 0, behaviors => ['thermal'],
                estimated_value_min => 8, estimated_value_max => 12,
            )->save;
        }
    }

    my $t = TestEnv->create_app;
    $t->app->log->level('fatal');
    if (!$opts{no_login}) {
        $t->post_ok('/sessions', json => { displayName => $opts{username} // 'player' })
            ->status_is(200);
    }

    # The CSRF token is stable for the session (csrf_token helper mints it
    # once); capture it here because later responses (204s, view JSON) do
    # not necessarily carry it — a stale read hands back '' and the write
    # path 302s to /login.
    my $csrf = $t->tx && $t->tx->res->json ? ($t->tx->res->json->{csrf_token} // '') : '';

    return ($t, { chars => $chars, char => $char, csrf => $csrf });
}

sub _char_row {
    my ($world) = @_;
    my ($c) = @{ $world->{chars}->find(sub { $_[0]->{name} eq 'player' }) };
    return $c;
}

sub _begin {
    my ($t, $route, $csrf) = @_;
    $t->post_ok($route => { 'X-CSRF-Token' => $csrf // '' })->status_is(200);
}

# ── Golden assertion ───────────────────────────────────────────────────
# is_deeply on sorted keys gives a two-way diff: a dropped key fails as a
# missing element, a new key as an unexpected element.
sub golden_keys {
    my ($json, $where, $expected) = @_;
    is_deeply([sort keys %{ $json // {} }], $expected, "$where: top-level key set");
}

# ── /game ──────────────────────────────────────────────────────────────

subtest 'game: unauthenticated 401 carries the error shape' => sub {
    my ($t) = setup_world(no_login => 1);
    $t->get_ok('/game' => { 'Accept' => 'application/json' })->status_is(401);
    golden_keys($t->tx->res->json, '/game (anon)', [qw(error ok)]);
    is($t->tx->res->json->{ok}, 0, 'ok => 0');
};

subtest 'game: fresh-player golden key set' => sub {
    my ($t, $world) = setup_world();
    $t->get_ok('/game' => {Accept => 'application/json'})->status_is(200);
    my $json = $t->tx->res->json;

    # Always-present keys. season_recap is absent (no archived-season
    # records); show_orientation is present (first-time human player).
    golden_keys($json, '/game', [qw(
        csrf_token faction_state factions market_visit ok onboarding_notices
        player prospecting season shed show_orientation unit_status world_message
    )]);

    is($json->{ok}, 1, 'ok => 1');
    is_deeply($json->{onboarding_notices}, [], 'no onboarding notices (all bits seen)');

    # Nested golden: the JS status strip (populateStatusStrip) and the bot
    # routine read these by name — a dropped key silently blanks the strip
    # or starves the bot's AP/skills/scrap decisions.
    is_deeply([sort keys %{ $json->{player} }],
        [qw(action_points action_points_max faction_sales name score scrap skills)],
        '/game player: nested key set');
    is_deeply([sort keys %{ $json->{season} }], [qw(day label total_days)],
        '/game season: nested key set');

    # Activity slots are present-but-null while idle (keys ride along as
    # JSON null; the JS tab payloads fill them when an activity begins).
    is($json->{prospecting}, undef, 'prospecting null while idle');
    is($json->{market_visit}, undef, 'market_visit null while idle');
    is_deeply($json->{shed}, [], 'shed empty while idle');
};

# ── Fragment endpoints (JSON branch) ───────────────────────────────────

subtest 'home: golden key set' => sub {
    my ($t) = setup_world(shed_items => 1);
    $t->get_ok('/home')->status_is(200);
    golden_keys($t->tx->res->json, '/home', [qw(crier ok suggestions)]);
    is(ref $t->tx->res->json->{suggestions}, 'ARRAY', 'suggestions is an array');
};

subtest 'shed: golden key set and per-item bot contract' => sub {
    my ($t) = setup_world(shed_items => 1);
    $t->get_ok('/shed')->status_is(200);
    my $json = $t->tx->res->json;

    golden_keys($json, '/shed', [qw(_self count ok shed total)]);
    is($json->{count}, 1, 'one item counted');
    is($json->{total}, 1, 'one item total');

    # Nested golden: Bot::SellPolicy/PawnPolicy/Routine read these raw off
    # the JSON — decayed_value/original_value drive their value decisions,
    # banned gates pawn eligibility, id keys the offer POST. (TUNING.md:
    # "Bots read the raw decayed_value off /shed instead".) action_url /
    # method / disabled are market-active-only and absent here by design.
    my ($item) = @{ $json->{shed} };
    is_deeply([sort keys %$item],
        [qw(artifact_id banned behaviors condition days_in_shed decayed_value
            estimated_value_max estimated_value_min has_evolved icon id
            original_value push_count stage)],
        '/shed item: nested key set');
};

subtest 'skills: golden key set' => sub {
    my ($t) = setup_world();
    $t->get_ok('/skills')->status_is(200);
    golden_keys($t->tx->res->json, '/skills', [qw(_self ok skills)]);
    is(ref $t->tx->res->json->{skills}, 'ARRAY', 'skills is an array');
};

subtest 'idle: golden key set' => sub {
    my ($t) = setup_world();
    $t->get_ok('/idle')->status_is(200);
    golden_keys($t->tx->res->json, '/idle', [qw(_self can_market can_prospect ok shed_count)]);
};

subtest 'crier: golden key set' => sub {
    my ($t) = setup_world();
    $t->get_ok('/crier')->status_is(200);
    golden_keys($t->tx->res->json, '/crier', [qw(message ok)]);
};

subtest 'factions: golden key set' => sub {
    my ($t) = setup_world();
    $t->get_ok('/factions')->status_is(200);
    golden_keys($t->tx->res->json, '/factions',
        [qw(faction_sales faction_state factions ok standing)]);
};

subtest 'reference: golden key set' => sub {
    my ($t) = setup_world();
    $t->get_ok('/reference/faction_syndicate')->status_is(200);
    golden_keys($t->tx->res->json, '/reference/:id', [qw(entry ok)]);
};

subtest 'account: golden key set' => sub {
    my ($t) = setup_world();
    $t->get_ok('/account')->status_is(200);
    my $json = $t->tx->res->json;
    golden_keys($json, '/account', [qw(_self archive ok)]);
    is(ref $json->{archive}, 'ARRAY', 'archive is an array');
};

subtest 'result: 204 without a result, golden key set with one' => sub {
    my ($t, $world) = setup_world();

    # No result stashed: the endpoint answers 204 (empty body) — the JS
    # result overlay simply stays closed.
    $t->get_ok('/result')->status_is(204);

    # Seed an outcome through the model (precondition pattern: direct model
    # setup is fine; production entry points are covered elsewhere).
    my $c = _char_row($world);
    $c->setCol('result', { outcome => 'stopped', activity_type => 'prospecting' });
    $c->save;

    $t->get_ok('/result')->status_is(200);
    golden_keys($t->tx->res->json, '/result', [qw(can_continue ok result)]);
    is($t->tx->res->json->{result}{outcome}, 'stopped', 'outcome echoes back');
};

# ── Activity views: 204 while idle, golden key set in flight ───────────

subtest 'prospecting: 204 while idle, golden key set in flight' => sub {
    my ($t, $world) = setup_world();
    $t->get_ok('/prospecting')->status_is(204);

    _begin($t, '/prospecting/begin', $world->{csrf});
    $t->get_ok('/prospecting')->status_is(200);
    golden_keys($t->tx->res->json, '/prospecting (in flight)', [qw(_self ok prospecting)]);
    is(ref $t->tx->res->json->{prospecting}, 'HASH', 'prospecting carries the artifact view');
};

subtest 'market: 204 while idle, golden key set in flight' => sub {
    my ($t, $world) = setup_world(shed_items => 1);
    $t->get_ok('/market')->status_is(204);

    _begin($t, '/market/begin', $world->{csrf});
    $t->get_ok('/market')->status_is(200);
    golden_keys($t->tx->res->json, '/market (in flight)', [qw(_self market_visit ok)]);
    is(ref $t->tx->res->json->{market_visit}, 'HASH', 'market_visit carries the customer view');
};

done_testing;