use Modern::Perl;
use Test::More;
use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestWorld;

my ($t, $w) = TestWorld->create(
    username => 'pawn-test',
    season   => { faction_climate => { banned_traits => ['restricted'] } },
    char     => {
        ap   => 0, ap_max => 15,
        cols => { current_view => 'pawn' },
    },
    shed     => [ {
        artifact_id         => 'test_restricted',
        original_value      => 20, decayed_value => 20,
        behaviors           => ['restricted'],
        estimated_value_min => 15, estimated_value_max => 25,
    } ],
);

# Put the character into a pawn session (pending activity) so the broker
# panel renders the exhausted state rather than the idle arrival.
my $char = $w->{char};
my $act = $t->app->activities->create(
    char_id => $char->getCol('id'),
    type    => 'pawn',
    phase   => 'idle',
);
$act->save;
$char->setCol('pending_activity_id', $act->getCol('id'));
$char->setCol('current_view', 'pawn');
$char->save;

my $csrf = $w->{csrf};

# Broker panel shows exhausted state
$t->get_ok('/pawn?_format=fragment')
  ->status_is(200)
  ->content_like(qr/no more budget/);

# PAWN button is disabled (no data-action-url)
$t->get_ok('/shed?_format=fragment&view=pawn')
  ->status_is(200)
  ->content_like(qr/disabled/)
  ->content_like(qr/no budget/);

# Offer action still returns 409 (safety net)
my ($item) = @{ $t->app->shed->find(sub { 1 }) };
$t->post_ok('/pawn/offer' => {'X-CSRF-Token' => $csrf} => json => { shed_item_id => $item->getCol('id') })
  ->status_is(409)
  ->json_has('/error')
  ->json_like('/error', qr/AP exhausted/);

done_testing;