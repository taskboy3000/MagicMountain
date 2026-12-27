use Modern::Perl;
use Test::More;
use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestWorld;

# Unauthenticated access redirects to login
my ($t) = TestWorld->create(no_login => 1);
$t->get_ok('/pawn')->status_is(302);

# A player must not be able to trade while another activity is in flight: the
# lazy create in _activity_action repoints pending_activity_id at a fresh pawn
# row and orphans the in-progress activity, losing whatever it was holding.
subtest 'POST /pawn/offer refuses while a prospecting expedition is active' => sub {
    my ($t2, $w) = TestWorld->create(
        username => 'orphan-test',
        season   => { faction_climate => { banned_traits => ['restricted'] } },
        char     => {
            ap   => 5, ap_max => 15,
            cols => { current_view => 'pawn' },
        },
        shed     => [ {
            artifact_id         => 'test_restricted',
            original_value      => 20, decayed_value => 20,
            behaviors           => ['restricted'],
            estimated_value_min => 15, estimated_value_max => 25,
        } ],
    );

    # An in-flight prospecting expedition the pawn offer must not orphan.
    my $char  = $w->{char};
    my $prosp = $t2->app->activities->create(
        char_id => $char->getCol('id'),
        type    => 'prospecting',
        phase   => 'processing',
    );
    $prosp->save;
    my $prosp_id = $prosp->getCol('id');
    $char->setCol('pending_activity_id', $prosp_id);
    $char->save;

    my $csrf = $w->{csrf};
    my ($item) = @{ $t2->app->shed->find(sub { 1 }) };
    $t2->post_ok('/pawn/offer' => {'X-CSRF-Token' => $csrf} => json => {
        shed_item_id => $item->getCol('id'),
    })->status_is(400)->json_is('/ok' => 0);

    # The expedition is untouched: still pending, still mid-processing, and
    # no pawn activity row was created in its place.
    my $chars = $t2->app->characters;
    $chars->load;
    is($chars->get($char->getCol('id'))->getCol('pending_activity_id'), $prosp_id,
       'pending_activity_id still points at the expedition');

    my $activities = $t2->app->activities;
    $activities->load;
    my $still = $activities->get($prosp_id);
    ok($still, 'the prospecting activity row still exists');
    is($still->getCol('phase'), 'processing', 'and is still mid-processing');
    is(scalar @{ $activities->find(sub { $_[0]->{type} eq 'pawn' }) }, 0,
       'no pawn activity row was created');

    my $shed = $t2->app->shed;
    $shed->load;
    ok($shed->get($item->getCol('id')), 'the artifact was not sold');

    $chars->load;
    is($chars->get($char->getCol('id'))->getCol('action_points'), 5,
       'no AP was consumed');
};

done_testing;