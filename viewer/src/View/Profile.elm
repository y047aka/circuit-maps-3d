module View.Profile exposing (Config, view, width)

{-| The lap's heights unrolled against how far round it each stands: the reading the 3D
drawing cannot give exactly, and where a sampled height that jumps shows at once. The
spec's lines stand across it and the cursor is shared with the drawing.

@docs Config, view, width

-}

import Circuit.Track exposing (Track, heightAt)
import Html exposing (Html)
import Html.Attributes as HA
import Html.Events as HE
import Json.Decode as Decode
import Svg exposing (Svg, g, line, polyline, rect, svg, text, text_)
import Svg.Attributes as SA
import View.Tiers as Tiers


type alias Config msg =
    { track : Track
    , lines : List { at : Float, label : String, colour : String }
    , sectors : List { from : Float, to : Float, label : String, colour : String }
    , base : Maybe (List { metres : Float, height : Float })
    , cursor : Maybe Float
    , onCursor : Float -> msg
    }


width : Float
width =
    1000


height : Float
height =
    190


pad : { left : Float, right : Float, top : Float, bottom : Float }
pad =
    { left = 48, right = 12, top = 40, bottom = 22 }


view : Config msg -> Html msg
view config =
    let
        track =
            config.track

        heights =
            List.filterMap (\m -> Maybe.map (\h -> ( m.metres, h )) m.height) track.marks

        baseHeights =
            Maybe.withDefault [] config.base |> List.map .height

        all =
            List.map Tuple.second heights ++ baseHeights

        low =
            List.minimum all |> Maybe.withDefault 0

        high =
            List.maximum all |> Maybe.withDefault 1

        span =
            max 5 (high - low)

        -- Round the axis out to tidy figures, so the scale can be read off it.
        step =
            niceStep span

        y0 =
            toFloat (floor (low / step)) * step

        y1 =
            toFloat (ceiling ((low + span) / step)) * step

        lapLength =
            max 1 track.length

        sx m =
            pad.left + m / lapLength * (width - pad.left - pad.right)

        sy h =
            height - pad.bottom - (h - y0) / max 1 (y1 - y0) * (height - pad.top - pad.bottom)

        ticks =
            List.range 0 (round ((y1 - y0) / step)) |> List.map (\i -> y0 + toFloat i * step)

        pointsOf =
            List.map (\( m, h ) -> f (sx m) ++ "," ++ f (sy h)) >> String.join " "

        -- Each sector's line runs from its first metre to its last, the heights there read
        -- off the line between the two points either side, so the sectors meet.
        edge m =
            Maybe.map (Tuple.pair m) (heightAt track m) |> Maybe.map List.singleton |> Maybe.withDefault []

        inSector s =
            edge s.from ++ List.filter (\( m, _ ) -> m > s.from && m < s.to) heights ++ edge s.to
    in
    Html.div
        [ HA.class "profile"
        , HE.on "pointerdown" (cursorAt lapLength config.onCursor)
        , HE.on "pointermove"
            (Decode.field "buttons" Decode.int
                |> Decode.andThen
                    (\b ->
                        if b == 1 then
                            cursorAt lapLength config.onCursor

                        else
                            Decode.fail "not held"
                    )
            )
        ]
        [ if List.isEmpty heights then
            Html.p [ HA.class "muted" ] [ Html.text "This geometry carries no heights." ]

          else
            svg [ SA.viewBox ("0 0 " ++ f width ++ " " ++ f height), SA.class "profile-svg" ]
                [ g []
                    (List.map
                        (\t ->
                            g []
                                [ line [ SA.x1 (f pad.left), SA.x2 (f (width - pad.right)), SA.y1 (f (sy t)), SA.y2 (f (sy t)), SA.stroke "rgba(255,255,255,0.08)" ] []
                                , text_ [ SA.x (f (pad.left - 6)), SA.y (f (sy t)), SA.textAnchor "end", SA.dominantBaseline "central", SA.class "axis" ] [ text (String.fromFloat t) ]
                                ]
                        )
                        ticks
                    )
                , g []
                    (List.map
                        (\( tier, l ) ->
                            g []
                                [ line [ SA.x1 (f (sx l.at)), SA.x2 (f (sx l.at)), SA.y1 (f (pad.top - 12 * toFloat tier)), SA.y2 (f (height - pad.bottom)), SA.stroke l.colour, SA.strokeOpacity "0.5", SA.strokeDasharray "3 3" ] []
                                , text_ [ SA.x (f (sx l.at)), SA.y (f (pad.top - 6 - 12 * toFloat tier)), SA.textAnchor "middle", SA.fill l.colour, SA.class "axis" ] [ text l.label ]
                                ]
                        )
                        (Tiers.tiered (lapLength * 0.04) config.lines)
                    )
                , case config.base of
                    Just base ->
                        polyline [ SA.points (pointsOf (List.map (\b -> ( b.metres, b.height )) base)), SA.fill "none", SA.stroke "#fb923c", SA.strokeWidth "1.5", SA.strokeDasharray "6 4" ] []

                    Nothing ->
                        text ""
                , if List.isEmpty config.sectors then
                    polyline [ SA.points (pointsOf heights), SA.fill "none", SA.stroke "#e5e7eb", SA.strokeWidth "2" ] []

                  else
                    g [] (List.map (\s -> polyline [ SA.points (pointsOf (inSector s)), SA.fill "none", SA.stroke s.colour, SA.strokeWidth "2" ] []) config.sectors)
                , g [] (List.map (\( m, h ) -> rect [ SA.x (f (sx m - 1.5)), SA.y (f (sy h - 1.5)), SA.width "3", SA.height "3", SA.fill "rgba(253,224,71,0.7)" ] []) heights)
                , text_ [ SA.x (f pad.left), SA.y (f (height - 4)), SA.class "axis" ] [ text "0 m" ]
                , text_ [ SA.x (f (width - pad.right)), SA.y (f (height - 4)), SA.textAnchor "end", SA.class "axis" ] [ text (f lapLength ++ " m") ]
                , case config.cursor of
                    Just m ->
                        line [ SA.x1 (f (sx m)), SA.x2 (f (sx m)), SA.y1 (f pad.top), SA.y2 (f (height - pad.bottom)), SA.stroke "#f472b6", SA.strokeWidth "1.5" ] []

                    Nothing ->
                        text ""
                ]
        ]


{-| Where round the lap a pointer on the chart stands. The chart's children take no
pointer, so the offset read is always the chart's own.
-}
cursorAt : Float -> (Float -> msg) -> Decode.Decoder msg
cursorAt lapLength toMsg =
    Decode.map2
        (\x w ->
            let
                inBox =
                    x / max 1 w * width
            in
            toMsg (clamp 0 lapLength ((inBox - pad.left) / (width - pad.left - pad.right) * lapLength))
        )
        (Decode.field "offsetX" Decode.float)
        (Decode.at [ "currentTarget", "clientWidth" ] Decode.float)


niceStep : Float -> Float
niceStep span =
    let
        raw =
            span / 4

        magnitude =
            10 ^ toFloat (floor (logBase 10 raw))

        r =
            raw / magnitude
    in
    magnitude
        * (if r < 1.5 then
            1

           else if r < 3.5 then
            2

           else if r < 7.5 then
            5

           else
            10
          )


f : Float -> String
f value =
    String.fromFloat (toFloat (round (value * 10)) / 10)
