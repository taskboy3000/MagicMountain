use Modern::Perl;
use Test::More;

use FindBin;
use lib ("$FindBin::Bin/../lib", "$FindBin::Bin/lib");
use TestWorld;

# The leaderboard ranks every character in the active season, so the world
# carries three of them (the 'player' account itself has no character).
my ($t, $w) = TestWorld->create(username => 'player', no_char => 1);
my $account_id = $w->{account}->getCol('id');
$t->app->characters->create(name => 'alice', account_id => $account_id, season_id => 's1',
    score => 30, scrap => 5,  action_points => 15, action_points_max => 15)->save;
$t->app->characters->create(name => 'bob',   account_id => $account_id, season_id => 's1',
    score => 50, scrap => 10, action_points => 15, action_points_max => 15)->save;
$t->app->characters->create(name => 'carol', account_id => $account_id, season_id => 's1',
    score => 20, scrap => 0,  action_points => 15, action_points_max => 15)->save;

$t->get_ok('/leaderboard')
  ->status_is(200)
  ->json_is('/ok' => 1)
  ->json_has('/leaderboard')
  ->json_is('/leaderboard/0/rank'  => 1)->json_is('/leaderboard/0/name'  => 'bob')  ->json_is('/leaderboard/0/score' => 50)->json_is('/leaderboard/0/bot' => 0)->json_is('/leaderboard/0/badge' => undef)
  ->json_is('/leaderboard/1/rank'  => 2)->json_is('/leaderboard/1/name'  => 'alice')->json_is('/leaderboard/1/score' => 30)->json_is('/leaderboard/1/bot' => 0)->json_is('/leaderboard/1/badge' => undef)
  ->json_is('/leaderboard/2/rank'  => 3)->json_is('/leaderboard/2/name'  => 'carol')  ->json_is('/leaderboard/2/score' => 20)->json_is('/leaderboard/2/bot' => 0)->json_is('/leaderboard/2/badge' => undef);

done_testing;
