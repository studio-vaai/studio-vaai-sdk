import "./core.tsp";

using TypeSpec.Http;
using TypeSpec.OpenAPI;

namespace StudioVaaiServer {
  @doc("A product of your shop.")
  model ProductSummary {
    productId: string;
  }

  @doc("The products of your shop that can be tried on.")
  model ProductCatalog {
    products: ProductSummary[];
  }

  @doc("One sellable combination of a product. Pass its `id` as `variantId` to `createTryOn`.")
  model ProductVariant {
    id: string;

    @doc("This variant's value on every axis the product is sold by, in your shop's own ids: for example `{ colorway: \"A100-259\", size: \"XS\" }`. Keys are `colorway` and `size`, plus any further axis of the product. Use them to match the variant to your storefront's selection and to add it to the cart.")
    @example(#{ colorway: "A100-259", size: "XS" })
    foreignVariantIds: Record<string>;

    @doc("Your shop's own id for this combination, such as its variant id or SKU, when the product names one. Use it to add the variant to the cart directly.")
    @example("44718293")
    foreignId?: string;
  }

  @doc("What the API knows about a product: its variants. Names, prices, photos and ordering stay with your storefront.")
  model ProductDetails {
    productId: string;

    @doc("Every variant that can be tried on.")
    variants: ProductVariant[];
  }

  @doc("Read your shop's products that can be tried on.")
  @tag("catalog")
  interface Catalog {
    @get
    @route("/products")
    @operationId("listProducts")
    @summary("List products")
    @doc("List your shop's products that can be tried on. Needs no session.")
    listProducts(...ApiVersionHeader):
      | {
          ...NoStoreResponseHeaders;
          @statusCode _: 200;
          @body catalog: ProductCatalog;
        }
      | AuthenticatedProblemResponses;

    @get
    @route("/products/by-foreign-id/{foreignId}")
    @operationId("getProductByForeignId")
    @summary("Get a product by your id")
    @doc("Get a product by the id your storefront uses for it. `product-not-found` means it can't be tried on: hide the try-on entry point. Needs no session.")
    getProductByForeignId(
      ...ApiVersionHeader,
      @doc("Your shop's id for the product.")
      @path
      foreignId: string,
    ):
      | {
          ...NoStoreResponseHeaders;
          @statusCode _: 200;
          @body product: ProductDetails;
        }
      | ProblemResponse<404, ProductNotFoundProblem>
      | AuthenticatedProblemResponses;

    @get
    @route("/products/{productId}")
    @operationId("getProductDetails")
    @summary("Get a product")
    @doc("Get a product's variants. Products of other shops are `product-not-found`. Needs no session.")
    getProductDetails(...ApiVersionHeader, @path productId: string):
      | {
          ...NoStoreResponseHeaders;
          @statusCode _: 200;
          @body product: ProductDetails;
        }
      | ProblemResponse<400, InvalidProductIdProblem>
      | ProblemResponse<404, ProductNotFoundProblem>
      | AuthenticatedProblemResponses;
  }
}
