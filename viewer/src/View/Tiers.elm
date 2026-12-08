module View.Tiers exposing (tiered)

{-| Labels of lines that stand close together, set on different rows so that neither
covers the other: Monza's Start and Pit Out stand 23 m apart.

@docs tiered

-}


{-| Each line with the row its label goes on: the first row, unless the line stands
within `near` of the one before it, in which case the row after that one's (of three).
-}
tiered : Float -> List { a | at : Float } -> List ( Int, { a | at : Float } )
tiered near lines =
    List.sortBy .at lines
        |> List.foldl
            (\line ( placed, previous ) ->
                let
                    tier =
                        case previous of
                            Just ( at, row ) ->
                                if line.at - at < near then
                                    modBy 3 (row + 1)

                                else
                                    0

                            Nothing ->
                                0
                in
                ( ( tier, line ) :: placed, Just ( line.at, tier ) )
            )
            ( [], Nothing )
        |> Tuple.first
        |> List.reverse
