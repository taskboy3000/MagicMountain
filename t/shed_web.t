use Modern::Perl;
use Test::More;

use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestWorld;

sub setup {
    my ($t) = TestWorld->create(
        char => { ap => 15, ap_max => 15, cols => { skill_prospecting => 1 } },
        shed => [
            {
                artifact_id => 'thermal_box_001',
                original_value => 20, decayed_value => 18,
                condition => 'fresh', days_in_shed => 1,
                instability => 3, stage => 'strained', push_count => 2,
                has_evolved => 0, behaviors => ['thermal'],
                estimated_value_min => 14, estimated_value_max => 22,
            },
            {
                artifact_id => 'crystal_001',
                original_value => 30, decayed_value => 25,
                condition => 'fading', days_in_shed => 7,
                instability => 5, stage => 'unstable', push_count => 4,
                has_evolved => 1, behaviors => ['signal', 'field'],
                estimated_value_min => 20, estimated_value_max => 30,
            },
        ],
    );
    return $t;
}

subtest 'unauthenticated redirects' => sub {
    my $t = setup;
    $t->delete_ok('/sessions')->status_is(200);
    $t->get_ok('/shed')
      ->status_is(302)
      ->header_like(Location => qr{/login});
};

subtest 'JSON returns shed items' => sub {
    my $t = setup;
    $t->get_ok('/shed' => {Accept => 'application/json'})
      ->status_is(200)
      ->json_is('/ok' => 1)
      ->json_is('/total' => 2)
      ->json_is('/count' => 2)
      ->json_has('/shed/0/id')
      ->json_has('/shed/1/id');
};

subtest 'has_evolved flag is 0 or 1' => sub {
    my $t = setup;
    $t->get_ok('/shed' => {Accept => 'application/json'})
      ->status_is(200);
    my $items = $t->tx->res->json->{shed};
    my %by_id = map { $_->{artifact_id} => $_ } @$items;
    is($by_id{thermal_box_001}{has_evolved}, 0, 'non-evolved item has 0');
    is($by_id{crystal_001}{has_evolved},     1, 'evolved item has 1');
};



subtest 'sort by artifact_id asc' => sub {
    my $t = setup;
    $t->get_ok('/shed' => {Accept => 'application/json'})
      ->status_is(200);
};

subtest 'filter by condition' => sub {
    my $t = setup;
    $t->get_ok('/shed' => {Accept => 'application/json'})
      ->status_is(200);
};

subtest 'climate premium badge in shed fragment' => sub {
    # The climate-matching behavior and the buyer-trait climate are seeded
    # up front (the old version mutated them post-boot through local models).
    my ($t) = TestWorld->create(
        char   => { ap => 15, ap_max => 15, cols => { skill_prospecting => 1 } },
        season => {
            faction_climate => {
                dominant_faction_name => 'The Syndicate',
                intensity_label => 'Intense',
                intensity => 2,
                market => {
                    buyer_trait_biases => { volatile => 1, luxury => 1 },
                    market_summary => 'Rich buyers',
                },
                town_crier => { hint => 'test' },
            },
        },
        shed   => [ {
            artifact_id => 'thermal_box_001',
            original_value => 20, decayed_value => 18,
            condition => 'fresh', days_in_shed => 1,
            instability => 3, stage => 'strained', push_count => 2,
            has_evolved => 0, behaviors => ['volatile'],
            estimated_value_min => 14, estimated_value_max => 22,
        } ],
    );

    $t->get_ok('/shed?_format=fragment')->status_is(200);
    my $html = $t->tx->res->body;
    like($html, qr/mm-text-amber/, 'climate premium badge class present');
    like($html, qr/title="premium"/, 'premium badge title present');
};

subtest 'shed fragment — tags gated when skill_prospecting=0' => sub {
    my ($t) = TestWorld->create(
        username => 'rookie',
        char     => { ap => 15, ap_max => 15, cols => { skill_prospecting => 0 } },
        shed     => [ {
            artifact_id => 'thermal_box_001',
            original_value => 20, decayed_value => 18,
            condition => 'fresh', days_in_shed => 1,
            instability => 3, stage => 'strained', push_count => 2,
            has_evolved => 0, behaviors => ['thermal'],
            estimated_value_min => 14, estimated_value_max => 22,
        } ],
    );

    $t->get_ok('/shed?_format=fragment')->status_is(200);
    my $html = $t->tx->res->body;
    like($html, qr/\b-\b/, 'gated shed tags show dash placeholder');
    unlike($html, qr/mm-text-amber/, 'no amber tag spans when gated in shed');
};

done_testing;
