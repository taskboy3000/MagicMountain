use Modern::Perl;
use Test::More;
use Test::Mojo;
use File::Temp qw(tempdir);
use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestEnv;

use MagicMountain::Model::Account;
use MagicMountain::Model::Character;
use MagicMountain::Model::Season;
use MagicMountain::Model::ShedItem;

# P2.5 regression gate: the broker template renders a finished view
# model handed to it by the pawn activity. No app access, no rand(),
# no game rules in the template — state selection, flavor text, and
# the "Offer Another" button rule all come from Activity::Pawn.

sub _setup {
    my %opts = @_;
    my $dataDir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $dataDir;

    MagicMountain::Model::Season->new(file => "$dataDir/seasons.json")
        ->create(
        id => 's1', label => 'Test', status => 'active', day => 1, length => 30,
        faction_climate => { banned_traits => $opts{banned_traits} // ['restricted'] },
        )->save;

    my $accts = MagicMountain::Model::Account->new(file => "$dataDir/accounts.json");
    my $a = $accts->create(username => $opts{username} // 'broker-test');
    $a->save;

    my $chars = MagicMountain::Model::Character->new(file => "$dataDir/characters.json");
    $chars->create(
        name => $opts{username} // 'broker-test',
        account_id => $a->getCol('id'), season_id => 's1',
        score => 0, scrap => 0,
        action_points => $opts{ap} // 15,
        action_points_max => $opts{ap_max} // 15,
        current_view => 'pawn',
    )->save;

    if ($opts{shed_items}) {
        my ($char) = @{ $chars->find(sub { 1 }) };
        my $shed = MagicMountain::Model::ShedItem->new(file => "$dataDir/shed.json");
        for my $i (1 .. $opts{shed_items}) {
            $shed->create(
                char_id => $char->getCol('id'), artifact_id => "restricted_$i",
                original_value => 10, decayed_value => 10,
                condition => 'fresh', days_in_shed => 0,
                instability => 0, stage => 'stable', push_count => 0,
                has_evolved => 0, behaviors => ['restricted'],
                estimated_value_min => 8, estimated_value_max => 12,
            )->save;
        }
    }

    my $t = TestEnv->create_app;
    $t->app->log->level('fatal');
    $t->post_ok('/sessions', json => { displayName => $opts{username} // 'broker-test' })->status_is(200);
    return $t;
}

# Put the character into a pawn session with the given customer result.
sub _start_pawn_session {
    my ($t, $customer) = @_;
    my $chars = $t->app->characters;
    $chars->load;
    my ($char) = @{ $chars->find(sub { 1 }) };

    my $acts = $t->app->activities;
    my $row = $acts->create(
        char_id => $char->getCol('id'),
        type    => 'pawn',
        phase   => $customer ? 'result' : 'idle',
        ($customer ? (customer => $customer) : ()),
    );
    $row->save;

    $char->setCol('pending_activity_id', $row->getCol('id'));
    $char->save;
    return $char;
}

# ── Unit: broker_view states ────────────────────────────────────────

subtest 'closed when nothing is pawnable' => sub {
    my $t = _setup(username => 'closed-none', ap => 15, shed_items => 0);
    my $char = $t->app->characters->find(sub { 1 })->[0];

    my $vm = $t->app->pawn->broker_view($char);
    is($vm->{state}, 'closed', 'no banned items: closed');
    ok($vm->{message}, 'closed state carries a flavor message');
};

subtest 'closed when out of AP even with stock' => sub {
    my $t = _setup(username => 'closed-ap', ap => 0, shed_items => 1);
    my $char = $t->app->characters->find(sub { 1 })->[0];

    my $vm = $t->app->pawn->broker_view($char);
    is($vm->{state}, 'closed', 'AP below offer cost: closed');
};

subtest 'idle arrival when in stock with AP' => sub {
    my $t = _setup(username => 'idle-arr', ap => 5, shed_items => 1);
    my $char = $t->app->characters->find(sub { 1 })->[0];

    my $vm = $t->app->pawn->broker_view($char);
    is($vm->{state}, 'idle', 'stock + AP: arrival state');
    ok($vm->{message}, 'arrival state carries flavor text');
};

subtest 'ap_exhausted mid-session without a pending result' => sub {
    my $t = _setup(username => 'exhausted', ap => 0, shed_items => 1);
    _start_pawn_session($t, undef);
    my $char = $t->app->characters->find(sub { 1 })->[0];

    my $vm = $t->app->pawn->broker_view($char);
    is($vm->{state}, 'ap_exhausted', 'in session, no budget: ap_exhausted');
};

subtest 'result wins over AP exhaustion' => sub {
    my $t = _setup(username => 'result-first', ap => 0, shed_items => 1);
    _start_pawn_session($t, { outcome => 'sold', value => 30, premium_mult => 2.5 });
    my $char = $t->app->characters->find(sub { 1 })->[0];

    my $vm = $t->app->pawn->broker_view($char);
    is($vm->{state}, 'result', 'pending result is never interrupted by AP exhaustion');
    is($vm->{deal}->{outcome}, 'sold', 'deal passed through');
    is($vm->{can_offer_next}, 1, 'banned stock still in shed: Offer Another shown');
};

subtest 'can_offer_next false once banned stock is gone' => sub {
    my $t = _setup(username => 'result-nogood', ap => 5, shed_items => 0);
    _start_pawn_session($t, { outcome => 'sold', value => 30, premium_mult => 2.5 });
    my $char = $t->app->characters->find(sub { 1 })->[0];

    my $vm = $t->app->pawn->broker_view($char);
    is($vm->{state}, 'result', 'result state with empty shed');
    is($vm->{can_offer_next}, 0, 'no banned stock left: Offer Another hidden');
};

subtest 'dangling pending FK falls back to closed/idle, not a crash' => sub {
    my $t = _setup(username => 'dangling', ap => 15, shed_items => 1);
    my $chars = $t->app->characters;
    $chars->load;
    my ($char) = @{ $chars->find(sub { 1 }) };
    $char->setCol('pending_activity_id', 'no-such-row');
    $char->save;

    my $vm = eval { $t->app->pawn->broker_view($char) };
    is($@, '', 'no crash on dangling FK');
    ok($vm && $vm->{state}, 'still returns a valid state');
};

# ── Web: fragment renders the view model blindly ────────────────────

subtest 'fragment renders each state without template-side logic' => sub {
    my $t = _setup(username => 'frag-closed', ap => 15, shed_items => 0);
    $t->get_ok('/pawn?_format=fragment')->status_is(200);
    like($t->tx->res->body, qr/PAWN SHOP/, 'closed panel renders');

    my $t2 = _setup(username => 'frag-idle', ap => 5, shed_items => 1);
    $t2->get_ok('/pawn?_format=fragment')->status_is(200);
    unlike($t2->tx->res->body, qr/PAWN SHOP — RESULT/, 'idle panel is not the result panel');

    my $t3 = _setup(username => 'frag-result', ap => 5, shed_items => 1);
    _start_pawn_session($t3, { outcome => 'sold', value => 42, premium_mult => 3.0 });
    $t3->get_ok('/pawn?_format=fragment')->status_is(200);
    like($t3->tx->res->body, qr/Sold for <strong>42 SCR<\/strong> \(3x\)/, 'result panel renders deal data');
    like($t3->tx->res->body, qr/Offer Another/, 'button shown when stock remains');

    my $t4 = _setup(username => 'frag-seized', ap => 5, shed_items => 0);
    _start_pawn_session($t4, { outcome => 'seized', value => 0, premium_mult => 2.0 });
    $t4->get_ok('/pawn?_format=fragment')->status_is(200);
    like($t4->tx->res->body, qr/SEIZED/, 'seized result renders');
    unlike($t4->tx->res->body, qr/Offer Another/, 'no Offer Another without stock');
};

subtest 'JSON path keeps the historical shape for the bot agent' => sub {
    my $t = _setup(username => 'json-closed', ap => 15, shed_items => 0);
    $t->get_ok('/pawn')->status_is(200)
      ->json_is('/ok' => 1)
      ->json_is('/pawn_closed' => 1);

    my $t2 = _setup(username => 'json-open', ap => 5, shed_items => 1);
    $t2->get_ok('/pawn')->status_is(200)
      ->json_is('/ok' => 1)
      ->json_is('/pawn_closed' => undef);
};

done_testing;