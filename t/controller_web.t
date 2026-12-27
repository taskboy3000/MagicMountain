use Modern::Perl;
use Test::More;

use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestWorld;

sub setup_with_char {
    my ($t) = TestWorld->create(
        char => { ap => 15, ap_max => 15 },
        shed => [ {
            artifact_id => 'test_cog',
            original_value => 10, decayed_value => 10,
            estimated_value_min => 8, estimated_value_max => 12,
        } ],
    );
    return $t;
}

sub _csrf { my $t = shift; $t->tx->res->json->{csrf_token} // '' }

subtest 'prospecting show returns JSON without _format' => sub {
    my $t = setup_with_char;
    my $csrf = _csrf($t);

    $t->post_ok('/prospecting/begin' => {'X-CSRF-Token' => $csrf})->status_is(200);

    $t->get_ok('/prospecting')
      ->status_is(200)
      ->json_has('/prospecting')
      ->json_has('/prospecting/id')
      ->json_has('/prospecting/stage');
};

subtest 'market show returns JSON without _format' => sub {
    my $t = setup_with_char;
    my $csrf = _csrf($t);

    $t->post_ok('/market/begin' => {'X-CSRF-Token' => $csrf})->status_is(200);

    $t->get_ok('/market')
      ->status_is(200)
      ->json_has('/market_visit')
      ->json_has('/market_visit/faction_id')
      ->json_has('/market_visit/irritation');
};

subtest '_require_character returns 404 for endpoints without character' => sub {
    my ($t) = TestWorld->create(username => 'lonely', no_char => 1);

    $t->get_ok('/idle?_format=fragment')
      ->status_is(404)
      ->json_is('/error', 'No character');
};

subtest 'idle show returns JSON without _format' => sub {
    my $t = setup_with_char;
    $t->get_ok('/idle')
      ->status_is(200)
      ->json_has('/can_prospect')
      ->json_has('/can_market');
};

subtest 'factions show returns JSON without _format' => sub {
    my $t = setup_with_char;
    $t->get_ok('/factions')
      ->status_is(200)
      ->json_has('/factions')
      ->json_has('/standing')
      ->json_has('/faction_sales');
};

subtest 'skills index returns JSON without _format' => sub {
    my $t = setup_with_char;
    $t->get_ok('/skills')
      ->status_is(200)
      ->json_has('/skills');
};

subtest 'prospecting show includes _self.actions' => sub {
    my $t = setup_with_char;
    my $csrf = _csrf($t);
    $t->post_ok('/prospecting/begin' => {'X-CSRF-Token' => $csrf})->status_is(200);
    $t->get_ok('/prospecting')
      ->status_is(200)
      ->json_has('/_self')
      ->json_has('/_self/actions')
      ->json_has('/_self/actions/0/attrs')
      ->json_has('/_self/actions/0/label');
};

subtest 'market show includes _self.actions' => sub {
    my $t = setup_with_char;
    my $csrf = _csrf($t);
    $t->post_ok('/market/begin' => {'X-CSRF-Token' => $csrf})->status_is(200);
    $t->get_ok('/market')
      ->status_is(200)
      ->json_has('/_self')
      ->json_has('/_self/actions')
      ->json_has('/_self/actions/0/attrs')
      ->json_has('/_self/actions/0/label');
};

subtest 'idle show includes _self.actions' => sub {
    my $t = setup_with_char;
    $t->get_ok('/idle')
      ->status_is(200)
      ->json_has('/_self')
      ->json_has('/_self/actions');
};

subtest 'account show includes _self.actions' => sub {
    my $t = setup_with_char;
    $t->get_ok('/account')
      ->status_is(200)
      ->json_has('/_self')
      ->json_has('/_self/actions');
};

subtest 'nav tabs include action_url on prospect tab' => sub {
    my $t = setup_with_char;
    $t->get_ok('/nav')
      ->status_is(200)
      ->json_has('/primary_tabs')
      ->json_has('/primary_tabs/1/action_url')
      ->json_hasnt('/primary_tabs/0/action_url');
};

done_testing;
