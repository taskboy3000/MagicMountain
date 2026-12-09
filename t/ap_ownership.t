use Modern::Perl;
use Test::More;
use Test::Mojo;
use File::Temp qw(tempdir);
use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestEnv;
use TestCharacter;

use MagicMountain::Model::Account;
use MagicMountain::Model::Character;
use MagicMountain::Model::Season;
use MagicMountain::Model::ShedItem;

# P2.1 regression gate: AP costs and availability rules must have ONE
# owner — each activity's transitions table (and, for prospecting's
# fluctuating entry cost, Prospecting::begin_ap_cost). These tests prove
# the read sides (navigation, idle screen, suggestions) and the write
# sides (activity handlers) derive from that single source, and that the
# shared _activity_action guards hold for every activity controller.

# ── Unit: AP ownership helpers ──────────────────────────────────────

subtest 'ap_cost_for reads the transitions table' => sub {
    my $t = TestEnv->create_app;
    $t->app->log->level('fatal');

    is($t->app->market->ap_cost_for('begin'), 1, 'market begin costs 1');
    is($t->app->prospecting->ap_cost_for('begin'), 2, 'prospecting begin costs 2');
    is($t->app->pawn->ap_cost_for('offer'), 1, 'pawn offer costs 1');
    is($t->app->market->ap_cost_for('no_such_action'), 0,
        'unknown action costs 0 (no silent crash)');
};

subtest 'check_ap enforces the derived cost, not a hardcoded one' => sub {
    my $t = TestEnv->create_app;
    $t->app->log->level('fatal');

    # Bare character stub for check_ap (no persistence needed).
    my $row = TestCharacter->new(action_points => 0);

    eval { $t->app->market->check_ap($row, 'begin') };
    like($@, qr/AP exhausted/, 'market begin dies at AP 0');

    $row->{action_points} = 1;
    eval { $t->app->market->check_ap($row, 'begin') };
    is($@, '', 'market begin passes at exactly its cost (1)');

    $row->{action_points} = 1;
    eval { $t->app->prospecting->check_ap($row, 'begin') };
    like($@, qr/AP exhausted/, 'prospecting begin dies at AP 1 (cost 2)');

    $row->{action_points} = 2;
    eval { $t->app->prospecting->check_ap($row, 'begin') };
    is($@, '', 'prospecting begin passes at exactly its cost (2)');
};

subtest 'begin_ap_cost tracks season daily modifiers' => sub {
    my $dataDir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $dataDir;
    my $t = TestEnv->create_app;
    $t->app->log->level('fatal');

    # Mutate the season the app actually considers active — app startup
    # auto-creates one if the data dir is empty, so never assume a
    # hand-created row is the one active_season() returns.
    my $season = $t->app->active_season;
    ok($season, 'app has an active season');

    is($t->app->prospecting->begin_ap_cost, 2,
        'no modifier: effective cost is the transitions-table base');

    $season->setCol('daily_modifiers', { prospect_ap_cost => 4 });
    $season->save;
    is($t->app->prospecting->begin_ap_cost, 4,
        'modifier raises the effective cost');
};

# ── Helpers for web-level tests ─────────────────────────────────────

sub _setup {
    my %opts = @_;
    my $dataDir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $dataDir;

    MagicMountain::Model::Season->new(file => "$dataDir/seasons.json")
        ->create(id => 's1', label => 'Test', status => 'active', day => 1, length => 30)->save;

    my $accts = MagicMountain::Model::Account->new(file => "$dataDir/accounts.json");
    my $a = $accts->create(username => $opts{username} // 'player');
    $a->save;

    my $chars = MagicMountain::Model::Character->new(file => "$dataDir/characters.json");
    $chars->create(
        name => $opts{username} // 'player',
        account_id => $a->getCol('id'), season_id => 's1',
        score => 0, scrap => 0,
        action_points => $opts{ap} // 15,
        action_points_max => $opts{ap_max} // 15,
        onboarding => 15,
    )->save;

    if ($opts{shed_items}) {
        my ($char) = @{ $chars->find(sub { $_[0]->{account_id} eq $a->getCol('id') }) };
        my $shed = MagicMountain::Model::ShedItem->new(file => "$dataDir/shed.json");
        for my $i (1 .. $opts{shed_items}) {
            $shed->create(
                char_id => $char->getCol('id'), artifact_id => "test_cog_$i",
                original_value => 10, decayed_value => 10,
                condition => 'fresh', days_in_shed => 0,
                instability => 0, stage => 'stable', push_count => 0,
                has_evolved => 0, behaviors => ['thermal'],
                estimated_value_min => 8, estimated_value_max => 12,
            )->save;
        }
    }

    my $t = TestEnv->create_app;
    $t->app->log->level('fatal');
    $t->post_ok('/sessions', json => { displayName => $opts{username} // 'player' })->status_is(200);
    return $t;
}

sub _csrf { my $t = shift; $t->tx->res->json->{csrf_token} // '' }

sub _tab {
    my ($t, $id) = @_;
    my $json = $t->tx->res->json;
    my ($tab) = grep { $_->{id} eq $id } @{ $json->{primary_tabs} };
    return $tab;
}

# ── Read sides follow the write-side cost ───────────────────────────

subtest 'navigation prospect tab tracks the derived prospecting cost' => sub {
    # AP exactly at the transitions-table cost (2): tab active.
    my $t = _setup(username => 'exact', ap => 2, shed_items => 1);
    $t->get_ok('/nav')->status_is(200);
    ok(_tab($t, 'prospect')->{active}, 'prospect active at exactly the cost');

    # One AP short: inactive, and the reason quotes the real cost.
    my $t2 = _setup(username => 'short', ap => 1);
    $t2->get_ok('/nav')->status_is(200);
    my $tab = _tab($t2, 'prospect');
    ok !$tab->{active}, 'prospect inactive one AP short';
    like $tab->{reason}, qr/2 required/, 'reason quotes the derived cost';
};

subtest 'navigation prospect tab tracks season modifiers' => sub {
    my $t = _setup(username => 'modded', ap => 3);
    my $season = $t->app->seasons->find(sub { $_[0]->{status} eq 'active' })->[0];
    $season->setCol('daily_modifiers', { prospect_ap_cost => 4 });
    $season->save;

    $t->get_ok('/nav')->status_is(200);
    my $tab = _tab($t, 'prospect');
    ok !$tab->{active}, 'prospect inactive when modifier raises cost above AP';
    like $tab->{reason}, qr/4 required/, 'reason quotes the MODIFIED cost';
};

subtest 'idle screen tracks the derived costs' => sub {
    my $t = _setup(username => 'idle-exact', ap => 2, shed_items => 1);
    $t->get_ok('/idle')->status_is(200);
    is($t->tx->res->json->{can_prospect}, Mojo::JSON->true, 'can_prospect at exactly the cost');
    is($t->tx->res->json->{can_market}, Mojo::JSON->true, 'can_market with AP and shed item');

    my $t2 = _setup(username => 'idle-short', ap => 1, shed_items => 1);
    $t2->get_ok('/idle')->status_is(200);
    is($t2->tx->res->json->{can_prospect}, Mojo::JSON->false,
        'can_prospect false one AP short');
    is($t2->tx->res->json->{can_market}, Mojo::JSON->true, 'can_market still true (cost 1)');
};

subtest 'suggestions track the derived costs' => sub {
    # The AP-gated prospect suggestion carries icon DRILL (advisory
    # ap_available); the low-scrap COIN hint also points at prospecting
    # but is not AP-gated, so assert on the icon, not the view.
    my $t = _setup(username => 'sugg', ap => 2, shed_items => 1);
    $t->get_ok('/home')->status_is(200);
    my @sugg = @{ $t->tx->res->json->{suggestions} // [] };
    ok((grep { $_->{icon} eq 'DRILL' && $_->{view} eq 'prospect' } @sugg),
        'AP-gated prospect suggestion at exactly the cost');
    ok((grep { $_->{view} eq 'bazaar' } @sugg), 'bazaar suggested with shed item');

    my $t2 = _setup(username => 'sugg-short', ap => 1, shed_items => 1);
    $t2->get_ok('/home')->status_is(200);
    my @sugg2 = @{ $t2->tx->res->json->{suggestions} // [] };
    ok(!(grep { $_->{icon} eq 'DRILL' && $_->{view} eq 'prospect' } @sugg2),
        'no AP-gated prospect suggestion one AP short');
    ok((grep { $_->{view} eq 'bazaar' } @sugg2), 'bazaar still suggested');
};

# ── Boundary: read side agrees with write side ──────────────────────

subtest 'prospecting begin succeeds at exactly the derived cost' => sub {
    my $t = _setup(username => 'boundary', ap => 2);
    my $csrf = _csrf($t);
    $t->post_ok('/prospecting/begin' => {'X-CSRF-Token' => $csrf})->status_is(200);

    my $t2 = _setup(username => 'boundary-short', ap => 1);
    my $csrf2 = _csrf($t2);
    $t2->post_ok('/prospecting/begin' => {'X-CSRF-Token' => $csrf2})
      ->status_is(409)
      ->json_like('/error', qr/AP exhausted/);
};

subtest 'prospecting begin respects a raised season modifier' => sub {
    my $t = _setup(username => 'mod-begin', ap => 3);
    my $season = $t->app->seasons->find(sub { $_[0]->{status} eq 'active' })->[0];
    $season->setCol('daily_modifiers', { prospect_ap_cost => 4 });
    $season->save;

    my $csrf = _csrf($t);
    $t->post_ok('/prospecting/begin' => {'X-CSRF-Token' => $csrf})
      ->status_is(409)
      ->json_like('/error', qr/AP exhausted/);
};

# ── Shared _activity_action guards ──────────────────────────────────

subtest 'market begin refused while prospecting is in flight' => sub {
    my $t = _setup(username => 'xact-guard', ap => 15, shed_items => 1);
    my $csrf = _csrf($t);
    $t->post_ok('/prospecting/begin' => {'X-CSRF-Token' => $csrf})->status_is(200);

    my $chars = $t->app->characters;
    $chars->load;
    my ($char) = grep { $_->getCol('name') eq 'xact-guard' }
        @{ $chars->find(sub { 1 }) };
    ok($char, 'character found');
    my $prosp_id = $char->getCol('pending_activity_id');
    ok($prosp_id, 'prospecting activity in flight');

    $t->post_ok('/market/begin' => {'X-CSRF-Token' => $csrf})
      ->status_is(400)
      ->json_is('/ok' => 0)
      ->json_like('/error', qr/Finish your current activity/);

    # The expedition must be untouched — no orphaning, no AP spent.
    $chars->load;
    my ($reloaded) = grep { $_->getCol('name') eq 'xact-guard' }
        @{ $chars->find(sub { 1 }) };
    is($reloaded->getCol('pending_activity_id'), $prosp_id,
        'pending_activity_id still points at the expedition');
    is($reloaded->getCol('action_points'), 13, 'no AP consumed by the refused begin');

    $t->app->activities->load;
    my @rows = @{ $t->app->activities->find(sub { $_[0]->{type} eq 'market_visit' }) };
    is(scalar @rows, 0, 'no market activity row was created');
};

subtest 'prospecting begin refused while a market visit is in flight' => sub {
    my $t = _setup(username => 'mguard', ap => 15, shed_items => 1);
    my $csrf = _csrf($t);
    $t->post_ok('/market/begin' => {'X-CSRF-Token' => $csrf})->status_is(200);

    my $chars = $t->app->characters;
    $chars->load;
    my ($char) = grep { $_->getCol('name') eq 'mguard' }
        @{ $chars->find(sub { 1 }) };
    ok($char, 'character found');
    my $market_id = $char->getCol('pending_activity_id');
    ok($market_id, 'market visit in flight');

    $t->post_ok('/prospecting/begin' => {'X-CSRF-Token' => $csrf})
      ->status_is(400)
      ->json_is('/ok' => 0)
      ->json_like('/error', qr/Finish your current activity/);

    $chars->load;
    my ($reloaded) = grep { $_->getCol('name') eq 'mguard' }
        @{ $chars->find(sub { 1 }) };
    is($reloaded->getCol('pending_activity_id'), $market_id,
        'pending_activity_id still points at the market visit');

    $t->app->activities->load;
    my @rows = @{ $t->app->activities->find(sub { $_[0]->{type} eq 'prospecting' }) };
    is(scalar @rows, 0, 'no prospecting activity row was created');
};

subtest 'non-begin actions need an activity of the right type' => sub {
    my $t = _setup(username => 'noact', ap => 15, shed_items => 1);
    my $csrf = _csrf($t);

    $t->post_ok('/market/send_away' => {'X-CSRF-Token' => $csrf})
      ->status_is(400)
      ->json_is('/error' => 'No active market visit');

    $t->post_ok('/prospecting/stop' => {'X-CSRF-Token' => $csrf})
      ->status_is(400)
      ->json_is('/error' => 'No active expedition');

    $t->post_ok('/pawn/dismiss' => {'X-CSRF-Token' => $csrf})
      ->status_is(400)
      ->json_is('/error' => 'No active pawn visit');
};

done_testing;