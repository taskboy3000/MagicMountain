use Modern::Perl;
use Test::More;

use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestWorld;

sub setup {
    my ($t) = TestWorld->create(
        char => { score => 42, scrap => 100, ap => 15, ap_max => 15 },
    );
    return $t;
}

sub _csrf { my $t = shift; $t->tx->res->json->{csrf_token} // '' }

subtest 'show — unauthenticated returns 401 with JSON accept' => sub {
    my ($t) = TestWorld->create(no_login => 1);
    $t->get_ok('/player' => {Accept => 'application/json'})->status_is(401);
};

subtest 'show — JSON returns player info' => sub {
    my $t = setup;
    $t->get_ok('/player')
      ->status_is(200)
      ->json_is('/ok' => 1)
      ->json_is('/player/displayName' => 'player')
      ->json_has('/player/id');
};

subtest 'show — fragment returns player name' => sub {
    my $t = setup;
    $t->get_ok('/player?_format=fragment')
      ->status_is(200)
      ->content_like(qr{player}, 'fragment has player name');
};

subtest 'show — fragment returns 204 when no character' => sub {
    my ($t) = TestWorld->create(username => 'lonely', no_char => 1);
    $t->get_ok('/player?_format=fragment')->status_is(204);
};

subtest 'destroy — deletes account and characters' => sub {
    my $t = setup;

    my $player_id = $t->tx->res->json->{player}{id};
    my $csrf = _csrf($t);

    $t->delete_ok('/player' => {'X-CSRF-Token' => $csrf})
      ->status_is(200)
      ->json_is('/ok' => 1);

    $t->app->accounts->load;
    ok !$t->app->accounts->get($player_id), 'account deleted';

    $t->app->characters->load;
    my @chars = @{ $t->app->characters->find(sub { $_[0]->{account_id} eq $player_id }) };
    is scalar @chars, 0, 'all characters deleted';
};

subtest 'destroy — unauthenticated returns 401 with JSON accept' => sub {
    my ($t) = TestWorld->create(no_login => 1);
    $t->delete_ok('/player' => {Accept => 'application/json'})->status_is(401);
};

subtest 'destroy — session cleared after account deletion' => sub {
    my $t = setup;
    my $csrf = _csrf($t);

    $t->delete_ok('/player' => {'X-CSRF-Token' => $csrf})
      ->status_is(200);

    $t->get_ok('/player' => {Accept => 'application/json'})->status_is(401);
};

done_testing;
