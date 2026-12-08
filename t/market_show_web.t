use Modern::Perl;
use Test::More;

use Test::Mojo;
use File::Temp qw(tempdir);
use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestEnv;

use MagicMountain::Model::Account;
use MagicMountain::Model::Character;
use MagicMountain::Model::ShedItem;
use MagicMountain::Model::Season;

# P1.1 regression (docs/review/ACTION_ITEMS.md): the market show GET used to
# clear last_sale/last_message on read and save, so any reload, fragment
# re-render, prefetch, or second tab destroyed the "last sale" message
# before the player read it. GET must not mutate state.

sub setup {
    my $dataDir = tempdir(CLEANUP => 1);
    $ENV{MM_DATA_DIR} = $dataDir;
    MagicMountain::Model::Season->new(file => "$dataDir/seasons.json")
        ->create(id => 's1', label => 'Test', status => 'active', day => 1, length => 30)->save;

    my $accts = MagicMountain::Model::Account->new(file => "$dataDir/accounts.json");
    my $a = $accts->create(username => 'player');
    $a->save;

    my $chars = MagicMountain::Model::Character->new(file => "$dataDir/characters.json");
    $chars->create(
        name => 'player', account_id => $a->getCol('id'), season_id => 's1',
        score => 0, scrap => 0, action_points => 15, action_points_max => 15,
    )->save;

    my $char = $chars->find(sub { 1 })->[0];
    my $char_id = $char->getCol('id');

    my $shed = MagicMountain::Model::ShedItem->new(file => "$dataDir/shed.json");
    $shed->create(
        char_id => $char_id, artifact_id => 'defense_item',
        original_value => 20, decayed_value => 20,
        condition => 'fresh', days_in_shed => 0,
        instability => 0, stage => 'stable', push_count => 0,
        has_evolved => 0, behaviors => ['defense'],
        estimated_value_min => 16, estimated_value_max => 24,
    )->save;

    my $t = TestEnv->create_app;
    $t->post_ok('/sessions', json => { displayName => 'player' })->status_is(200);
    return $t;
}

sub _csrf { my $t = shift; $t->tx->res->json->{csrf_token} // '' }

subtest 'market show renders last_sale/last_message without consuming them' => sub {
    my $t = setup;

    $t->post_ok('/market/begin' => {'X-CSRF-Token' => _csrf($t)})->status_is(200);

    my $char = $t->app->characters->find(sub { 1 })->[0];
    my $act  = $t->app->market->get($char->getCol('pending_activity_id'));
    ok($act && $act->customer, 'market visit active with a customer');

    # Simulate the post-sale state the sale paths produce (MarketVisit.pm
    # sets these on sale); set directly here to keep the test deterministic.
    $act->customer->{last_message} = 'The buyer pays well and looks satisfied.';
    $act->customer->{last_sale}    = { value => 42, sale_type => 'straight' };
    $act->save;

    # First render: the message and receipt are shown.
    $t->get_ok('/market?_format=fragment')->status_is(200)
      ->content_like(qr/The buyer pays well and looks satisfied\./,
        'first render shows last_message')
      ->content_like(qr/Sold for <strong>42<\/strong> scrap/,
        'first render shows last_sale receipt');

    # Second render: still shown — the GET must be idempotent (the bug:
    # the first render consumed and persisted the cleared state).
    $t->get_ok('/market?_format=fragment')->status_is(200)
      ->content_like(qr/The buyer pays well and looks satisfied\./,
        'second render still shows last_message')
      ->content_like(qr/Sold for <strong>42<\/strong> scrap/,
        'second render still shows last_sale receipt');

    # The GET must not have mutated persisted state.
    my $act2 = $t->app->market->get($char->getCol('pending_activity_id'));
    is($act2->customer->{last_message},
       'The buyer pays well and looks satisfied.',
       'persisted last_message untouched by GET');
    is($act2->customer->{last_sale}{value}, 42,
       'persisted last_sale untouched by GET');
};

done_testing;