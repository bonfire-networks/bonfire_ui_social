defimpl SEO.Site.Build, for: Bonfire.Data.Social.PostContent do
  use Bonfire.UI.Common

  def build(post_content, _conn) do
    debug(post_content)

    SEO.Site.build(
      title: Bonfire.UI.Social.PostContentSEO.title(post_content),
      description: Bonfire.UI.Social.PostContentSEO.description(post_content)
    )
  end

  # def unfurl(_page) do
  #   SEO.Unfurl.build([])
  # end
end

# defimpl SEO.Twitter.Build, for: Bonfire.Data.Social.PostContent do
#   use Bonfire.UI.Common

#   def build(post_content, _conn) do
#     SEO.Twitter.build(
#       creator: e(post_content, :pointer, :created, :creator, nil)
#     )
#   end
# end

defimpl SEO.OpenGraph.Build, for: Bonfire.Data.Social.PostContent do
  use Bonfire.UI.Common

  def build(post_content, _conn) do
    creator = Bonfire.UI.Social.PostContentSEO.creator(post_content)
    author = Bonfire.UI.Social.PostContentSEO.author(post_content, creator)

    title = Bonfire.UI.Social.PostContentSEO.title(post_content, author)
    description = Bonfire.UI.Social.PostContentSEO.description(post_content)

    first_media = List.first(e(post_content, :activity, :media, []))

    SEO.OpenGraph.build(
      title: title,
      detail:
        SEO.OpenGraph.Article.build(
          published_time: DatesTimes.date_from_pointer(post_content),
          # e(post_content, :pointer, :created, :creator, :profile, :name, nil) ||
          author: author,
          section: "Posts"
          # tag: post_content.tags
        ),
      #  a card only for a local post: a remote one has its own at its origin, and crawlers walking federated threads would otherwise have us render one for every remote post they reach. Public needs no check: SEO is only built for a logged-out visitor's page, which only loads when guests may read the post
      image:
        if Bonfire.Social.is_local?(
             e(post_content, :pointer, nil) ||
               post_content
           ) do
          Bonfire.UI.Common.SEOImage.absolute_url(
            Bonfire.UI.Common.SEOImage.generate_path(
              Enums.id(post_content),
              Enums.id(creator),
              title,
              description || e(post_content, :html_body, nil),
              author,
              card_overlay_path(first_media)
            )
          )
        end,
      # image: put_image(post_content),
      # url: Pages.page_path(post_content),
      # locale: "en_US",
      type: :article,
      description: description
    )
  end

  # the local file of the post's first media, to place on its card; nil when there is none, so the card is rendered once without an overlay
  defp card_overlay_path(media) do
    case from_ok(Media.thumbnail_url(media)) || from_ok(Media.media_url(media)) do
      url when is_binary(url) and url != "" -> Path.absname(String.trim_leading(url, "/"))
      _ -> nil
    end
  end
end

defimpl SEO.Twitter.Build, for: Bonfire.Data.Social.PostContent do
  use Bonfire.UI.Common

  def build(post_content, _conn) do
    SEO.Twitter.build(
      title: Bonfire.UI.Social.PostContentSEO.title(post_content),
      description: Bonfire.UI.Social.PostContentSEO.description(post_content),
      card: :summary_large_image
    )
  end
end

# defimpl SEO.Breadcrumb.Build, for: Bonfire.Data.Social.PostContent do
#   use Bonfire.UI.Common
#   alias Bonfire.Pages

#   def build(post_content, _conn) do
#     SEO.Breadcrumb.List.build(
#       [name: "Posts", item: "/posts"],
#       [name: e(post_content, :title, nil), 
#       #item: Pages.page_path(post_content)
#     ]
#     )
#   end
# end

# defp put_image(post_content) do
#   file = "/images/blog/#{post_content.id}.png"

#   exists? =
#     [Application.app_dir(:my_app), "/priv/static", file]
#     |> Path.join()
#     |> File.exists?()

#   if exists? do
#     Routes.static_url(@endpoint, file), image_alt: post_content.title}
#   else
#     nil
#   end
# end
