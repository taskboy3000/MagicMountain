use Modern::Perl;
use Test::More;

use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestWorld;

sub setup {
    my ($t) = TestWorld->create(char => { ap => 15, ap_max => 15 });
    return $t;
}

subtest 'unauthenticated returns 302' => sub {
    my $t = setup;
    $t->delete_ok('/sessions')->status_is(200);
    $t->get_ok('/reference/faction_syndicate')
      ->status_is(302)
      ->header_like(Location => qr{/login});
};

subtest 'unknown id returns 204' => sub {
    my $t = setup;
    $t->get_ok('/reference/nonexistent?_format=fragment')
      ->status_is(204);
};

subtest 'unknown id JSON returns 204' => sub {
    my $t = setup;
    $t->get_ok('/reference/nonexistent')
      ->status_is(204);
};

subtest 'fragment renders known entry' => sub {
    my $t = setup;
    $t->get_ok('/reference/faction_syndicate?_format=fragment')
      ->status_is(200)
      ->content_like(qr{SYND\.8TE}, 'title rendered')
      ->content_like(qr{Syndicate}, 'subtitle rendered')
      ->content_like(qr{/images/icon_syndicate\.svg}, 'icon URL rendered')
      ->content_like(qr{B\.L\.O\.T\.}, 'body text rendered');
};

subtest 'JSON endpoint returns entry' => sub {
    my $t = setup;
    $t->get_ok('/reference/faction_libremount', {'Accept' => 'application/json'})
      ->status_is(200)
      ->json_is('/ok' => 1)
      ->json_is('/entry/title' => 'LBR_MT.01')
      ->json_has('/entry/icon');
};

done_testing;
