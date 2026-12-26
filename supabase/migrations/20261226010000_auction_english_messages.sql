-- English error messages for auction_admin (text only; logic and grants unchanged)
do $m$
declare d text; t text[];
begin
  d := pg_get_functiondef('public.auction_admin(text,bigint,int,text)'::regprocedure);
  foreach t slice 1 in array array[
    array['Sirf admin ye kar sakta hai','Only an admin can do this'],
    array['Screen purani thi, dobara dabaiye','Screen was out of date, please tap again'],
    array['Auction abhi live nahi hai','The auction is not live'],
    array['Auction pehle hi shuru ho chuka hai','The auction has already started'],
    array['Koi approved player nahi hai','There are no approved players'],
    array['Team nahi mili','Team not found'],
    array['Ye team pehle se aage hai','This team already holds the highest bid'],
    array['Is team ke 11 players poore hain','This team already has 11 players'],
    array['Is team ke paas itna purse nahi hai','This team does not have enough purse left'],
    array['Pehle kisi team ki bid lagaiye','Place a bid for a team first'],
    array['Undo karne ko kuch nahi hai','There is nothing to undo'],
    array['Naam 1 se 30 akshar ka rakhiye','The name must be 1 to 30 characters'],
    array['Ye naam doosri team ka hai','Another team already has this name'],
    array['Reset sirf super admin kar sakta hai','Only the super admin can reset'],
    array['Ye action abhi nahi ho sakta','This action is not possible right now']
  ] loop
    d := replace(d, t[1], t[2]);
  end loop;
  execute d;
end $m$;
