use Modern::Perl;
use Test::More;

use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestWorld;

# P1.1 regression (docs/review/ACTION_ITEMS.md): the market show GET used to
# clear last_sale/last_message on read and save, so any reload, fragment
# re-render, prefetch, or second tab destroyed the "last sale" message
# before the player read it. GET must not mutate state.

sub setup {
    my ($t) = TestWorld->create(
        char => { ap => 15, ap_max => 15 },
        shed => [ {
            artifact_id => 'defense_item',
            original_value => 20, decayed_value => 20,
            behaviors => ['defense'],
            estimated_value_min => 16, estimated_value_max => 24,
        } ],
    );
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