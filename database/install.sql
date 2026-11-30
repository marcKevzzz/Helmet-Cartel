:ON ERROR EXIT
USE [master];
GO
IF DB_ID(N'HelmetCartelDB') IS NOT NULL
    THROW 50000, N'HelmetCartelDB already exists. Install into a fresh SQL Server instance or use your existing database.', 1;
CREATE DATABASE [HelmetCartelDB];
GO
USE [HelmetCartelDB];
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

PRINT N'Database context set to HelmetCartelDB.';
GO
-- =====================================================================================
-- SECTION 1: USER-DEFINED TABLE TYPES
-- =====================================================================================
IF NOT EXISTS (SELECT 1 FROM sys.table_types WHERE name = 'SaleLineInput' AND schema_id = SCHEMA_ID('dbo'))
BEGIN
    CREATE TYPE [dbo].[SaleLineInput] AS TABLE (
        [VariantId] [int] NOT NULL,
        [Quantity] [int] NOT NULL
    );
END;
GO
-- =====================================================================================
-- SECTION 2: SCALAR FUNCTIONS
-- =====================================================================================
-- Function: fn_BaseColorFromHex
-- 1. REFINED COLOR FAMILY HELPER
CREATE   FUNCTION dbo.fn_BaseColorFromHex(@ColorHex NVARCHAR(255))
RETURNS NVARCHAR(20)
AS
BEGIN
    IF @ColorHex IS NULL OR LEN(LTRIM(RTRIM(@ColorHex))) = 0
        RETURN NULL;

    DECLARE @CleanHex NVARCHAR(255) = LTRIM(RTRIM(@ColorHex));

    DECLARE @HashIdx INT = CHARINDEX(N'#', @CleanHex);
    IF @HashIdx > 0 AND LEN(@CleanHex) >= @HashIdx + 6
    BEGIN
        SET @CleanHex = SUBSTRING(@CleanHex, @HashIdx, 7);
    END
    ELSE
    BEGIN
        RETURN N'Multi';
    END

    IF LEN(@CleanHex) <> 7 OR LEFT(@CleanHex, 1) <> N'#'
        RETURN N'Multi';

    DECLARE @Hex NVARCHAR(16) = N'0123456789ABCDEF';
    DECLARE @R INT = (CHARINDEX(UPPER(SUBSTRING(@CleanHex, 2, 1)), @Hex) - 1) * 16
                   + CHARINDEX(UPPER(SUBSTRING(@CleanHex, 3, 1)), @Hex) - 1;
    DECLARE @G INT = (CHARINDEX(UPPER(SUBSTRING(@CleanHex, 4, 1)), @Hex) - 1) * 16
                   + CHARINDEX(UPPER(SUBSTRING(@CleanHex, 5, 1)), @Hex) - 1;
    DECLARE @B INT = (CHARINDEX(UPPER(SUBSTRING(@CleanHex, 6, 1)), @Hex) - 1) * 16
                   + CHARINDEX(UPPER(SUBSTRING(@CleanHex, 7, 1)), @Hex) - 1;

    IF @R < 0 OR @G < 0 OR @B < 0 RETURN N'Multi';

    DECLARE @MaxChannel INT = CASE
        WHEN @R >= @G AND @R >= @B THEN @R
        WHEN @G >= @B THEN @G
        ELSE @B
    END;
    DECLARE @MinChannel INT = CASE
        WHEN @R <= @G AND @R <= @B THEN @R
        WHEN @G <= @B THEN @G
        ELSE @B
    END;
    DECLARE @Delta DECIMAL(10,4) = @MaxChannel - @MinChannel;
    DECLARE @Hue DECIMAL(10,4);

    IF @MaxChannel <= 64 RETURN N'Black';
    IF @MinChannel >= 200 RETURN N'White';
    IF @Delta <= 32 RETURN N'Grey';

    SET @Hue = CASE
        WHEN @MaxChannel = @R THEN 60.0 * (@G - @B) / @Delta
        WHEN @MaxChannel = @G THEN 60.0 * ((@B - @R) / @Delta + 2)
        ELSE 60.0 * ((@R - @G) / @Delta + 4)
    END;
    IF @Hue < 0 SET @Hue = @Hue + 360;

    IF @Hue < 15 OR @Hue >= 345 RETURN N'Red';
    IF @Hue < 45 RETURN N'Orange';
    IF @Hue < 70 RETURN N'Yellow';
    IF @Hue < 165 RETURN N'Green';
    IF @Hue < 195 RETURN N'Cyan';
    IF @Hue < 255 RETURN N'Blue';
    IF @Hue < 315 RETURN N'Purple';
    RETURN N'Pink';
END;

GO

-- Function: fn_CalculateEffectivePrice
-- 3. FUNCTION TO SECURELY CALCULATE EFFECTIVE DISCOUNTED PRICE
CREATE   FUNCTION dbo.fn_CalculateEffectivePrice
(
    @BasePrice DECIMAL(18,2),
    @PriceAdjustment DECIMAL(18,2),
    @DiscountPercentage INT,
    @DiscountType NVARCHAR(20),
    @DiscountAmount DECIMAL(18,2),
    @StartDate DATETIME2,
    @EndDate DATETIME2,
    @IsActive BIT
)
RETURNS DECIMAL(18,2)
AS
BEGIN
    DECLARE @GrossPrice DECIMAL(18,2) = @BasePrice + ISNULL(@PriceAdjustment, 0.00);
    IF @GrossPrice <= 0 RETURN 0.00;

    DECLARE @Now DATETIME2 = SYSUTCDATETIME();
    DECLARE @IsDiscountValid BIT = 0;

    IF ISNULL(@IsActive, 1) = 1
       AND (@StartDate IS NULL OR @StartDate <= @Now)
       AND (@EndDate IS NULL OR @EndDate >= @Now)
    BEGIN
        SET @IsDiscountValid = 1;
    END;

    IF @IsDiscountValid = 0
    BEGIN
        -- Check if legacy DiscountPercentage is set without dates
        IF @DiscountPercentage > 0 AND @DiscountPercentage <= 100 AND @StartDate IS NULL AND @EndDate IS NULL
        BEGIN
            RETURN CONVERT(DECIMAL(18,2), @GrossPrice * (1.0 - (@DiscountPercentage / 100.0)));
        END;
        RETURN @GrossPrice;
    END;

    DECLARE @Effective DECIMAL(18,2) = @GrossPrice;

    IF (UPPER(LTRIM(RTRIM(ISNULL(@DiscountType, '')))) IN (N'FIXED_AMOUNT', N'FIXEDAMOUNT')) AND @DiscountAmount > 0
    BEGIN
        SET @Effective = @GrossPrice - @DiscountAmount;
    END
    ELSE IF @DiscountPercentage > 0
    BEGIN
        SET @Effective = @GrossPrice * (1.0 - (@DiscountPercentage / 100.0));
    END;

    IF @Effective < 0 SET @Effective = 0.00;
    RETURN CONVERT(DECIMAL(18,2), @Effective);
END;

GO

-- =====================================================================================
-- SECTION 3: TABLES, PRIMARY KEYS, INDEXES, AND CONSTRAINTS
-- =====================================================================================
-- Table: [dbo].[Roles]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[Roles](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[Name] [nvarchar](50) NOT NULL,
	[Description] [nvarchar](255) NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY],
UNIQUE NONCLUSTERED 
(
	[Name] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

ALTER TABLE [dbo].[Roles] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

-- Table: [dbo].[Users]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[Users](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[RoleId] [int] NOT NULL,
	[Email] [nvarchar](256) NOT NULL,
	[PasswordHash] [nvarchar](512) NOT NULL,
	[Salt] [nvarchar](128) NOT NULL,
	[PhoneNumber] [nvarchar](30) NULL,
	[IsActive] [bit] NOT NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
	[UpdatedAt] [datetime2](7) NULL,
	[FirstName] [nvarchar](100) NOT NULL,
	[LastName] [nvarchar](100) NOT NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY],
UNIQUE NONCLUSTERED 
(
	[Email] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

CREATE NONCLUSTERED INDEX [IX_Users_RoleId] ON [dbo].[Users]
(
	[RoleId] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

SET ANSI_PADDING ON
GO

CREATE UNIQUE NONCLUSTERED INDEX [UQ_Users_PhoneNumber] ON [dbo].[Users]
(
	[PhoneNumber] ASC
)
WHERE ([PhoneNumber] IS NOT NULL)
WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, IGNORE_DUP_KEY = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

ALTER TABLE [dbo].[Users] ADD  DEFAULT ((1)) FOR [IsActive]
GO

ALTER TABLE [dbo].[Users] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

-- Table: [dbo].[UserAddresses]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[UserAddresses](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[UserId] [int] NOT NULL,
	[AddressLabel] [nvarchar](50) NOT NULL,
	[RecipientName] [nvarchar](150) NULL,
	[PhoneNumber] [nvarchar](50) NULL,
	[StreetAddress] [nvarchar](255) NOT NULL,
	[Barangay] [nvarchar](100) NOT NULL,
	[City] [nvarchar](100) NOT NULL,
	[Province] [nvarchar](100) NOT NULL,
	[PostalCode] [nvarchar](20) NOT NULL,
	[DeliveryLandmark] [nvarchar](255) NULL,
	[IsDefault] [bit] NOT NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
	[UpdatedAt] [datetime2](7) NOT NULL,
 CONSTRAINT [PK_UserAddresses] PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

CREATE NONCLUSTERED INDEX [IX_UserAddresses_UserId_IsDefault] ON [dbo].[UserAddresses]
(
	[UserId] ASC,
	[IsDefault] DESC,
	[Id] DESC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

CREATE UNIQUE NONCLUSTERED INDEX [UX_UserAddresses_UserDefault] ON [dbo].[UserAddresses]
(
	[UserId] ASC
)
WHERE ([IsDefault]=(1))
WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, IGNORE_DUP_KEY = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

ALTER TABLE [dbo].[UserAddresses] ADD  CONSTRAINT [DF_UserAddresses_AddressLabel]  DEFAULT (N'Home') FOR [AddressLabel]
GO

ALTER TABLE [dbo].[UserAddresses] ADD  CONSTRAINT [DF_UserAddresses_IsDefault]  DEFAULT ((0)) FOR [IsDefault]
GO

ALTER TABLE [dbo].[UserAddresses] ADD  CONSTRAINT [DF_UserAddresses_CreatedAt]  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

ALTER TABLE [dbo].[UserAddresses] ADD  CONSTRAINT [DF_UserAddresses_UpdatedAt]  DEFAULT (sysutcdatetime()) FOR [UpdatedAt]
GO

-- Table: [dbo].[Categories]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[Categories](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[Name] [nvarchar](100) NOT NULL,
	[Slug] [nvarchar](100) NOT NULL,
	[Description] [nvarchar](500) NULL,
	[DisplayOrder] [int] NOT NULL,
	[IsActive] [bit] NOT NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY],
UNIQUE NONCLUSTERED 
(
	[Slug] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

ALTER TABLE [dbo].[Categories] ADD  DEFAULT ((0)) FOR [DisplayOrder]
GO

ALTER TABLE [dbo].[Categories] ADD  DEFAULT ((1)) FOR [IsActive]
GO

ALTER TABLE [dbo].[Categories] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

-- Table: [dbo].[Brands]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[Brands](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[Name] [nvarchar](100) NOT NULL,
	[LogoUrl] [nvarchar](255) NULL,
	[Website] [nvarchar](255) NULL,
	[IsActive] [bit] NOT NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY],
UNIQUE NONCLUSTERED 
(
	[Name] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

ALTER TABLE [dbo].[Brands] ADD  DEFAULT ((1)) FOR [IsActive]
GO

ALTER TABLE [dbo].[Brands] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

-- Table: [dbo].[SpecificationDefinitions]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[SpecificationDefinitions](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[SpecificationKey] [nvarchar](80) NOT NULL,
	[DisplayName] [nvarchar](120) NOT NULL,
	[IsActive] [bit] NOT NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
	[UpdatedAt] [datetime2](7) NULL,
 CONSTRAINT [PK_SpecificationDefinitions] PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY],
 CONSTRAINT [UQ_SpecificationDefinitions_Key] UNIQUE NONCLUSTERED 
(
	[SpecificationKey] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

ALTER TABLE [dbo].[SpecificationDefinitions] ADD  CONSTRAINT [DF_SpecificationDefinitions_IsActive]  DEFAULT ((1)) FOR [IsActive]
GO

ALTER TABLE [dbo].[SpecificationDefinitions] ADD  CONSTRAINT [DF_SpecificationDefinitions_CreatedAt]  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

-- Table: [dbo].[CategorySpecifications]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[CategorySpecifications](
	[CategoryId] [int] NOT NULL,
	[SpecificationId] [int] NOT NULL,
	[DisplayOrder] [int] NOT NULL,
	[IsRequired] [bit] NOT NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
 CONSTRAINT [PK_CategorySpecifications] PRIMARY KEY CLUSTERED 
(
	[CategoryId] ASC,
	[SpecificationId] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

ALTER TABLE [dbo].[CategorySpecifications] ADD  CONSTRAINT [DF_CategorySpecifications_DisplayOrder]  DEFAULT ((0)) FOR [DisplayOrder]
GO

ALTER TABLE [dbo].[CategorySpecifications] ADD  CONSTRAINT [DF_CategorySpecifications_IsRequired]  DEFAULT ((0)) FOR [IsRequired]
GO

ALTER TABLE [dbo].[CategorySpecifications] ADD  CONSTRAINT [DF_CategorySpecifications_CreatedAt]  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

ALTER TABLE [dbo].[CategorySpecifications]  WITH CHECK ADD  CONSTRAINT [CK_CategorySpecifications_DisplayOrder] CHECK  (([DisplayOrder]>=(0)))
GO

ALTER TABLE [dbo].[CategorySpecifications] CHECK CONSTRAINT [CK_CategorySpecifications_DisplayOrder]
GO

-- Table: [dbo].[Products]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[Products](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[CategoryId] [int] NOT NULL,
	[BrandId] [int] NOT NULL,
	[Name] [nvarchar](200) NOT NULL,
	[Slug] [nvarchar](220) NOT NULL,
	[Description] [nvarchar](max) NULL,
	[BasePrice] [decimal](18, 2) NOT NULL,
	[DiscountPercentage] [int] NOT NULL,
	[MainImageUrl] [nvarchar](500) NULL,
	[IsActive] [bit] NOT NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
	[UpdatedAt] [datetime2](7) NULL,
	[DiscountType] [nvarchar](20) NOT NULL,
	[DiscountAmount] [decimal](18, 2) NOT NULL,
	[DiscountStartDate] [datetime2](7) NULL,
	[DiscountEndDate] [datetime2](7) NULL,
	[DiscountIsActive] [bit] NOT NULL,
	[PublicationStatus] [nvarchar](20) NOT NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY],
UNIQUE NONCLUSTERED 
(
	[Slug] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY] TEXTIMAGE_ON [PRIMARY]
GO

CREATE NONCLUSTERED INDEX [IX_Products_BrandId] ON [dbo].[Products]
(
	[BrandId] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

CREATE NONCLUSTERED INDEX [IX_Products_CategoryId] ON [dbo].[Products]
(
	[CategoryId] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

ALTER TABLE [dbo].[Products] ADD  DEFAULT ((0)) FOR [DiscountPercentage]
GO

ALTER TABLE [dbo].[Products] ADD  DEFAULT ((1)) FOR [IsActive]
GO

ALTER TABLE [dbo].[Products] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

ALTER TABLE [dbo].[Products] ADD  CONSTRAINT [DF_Products_DiscountType]  DEFAULT (N'PERCENTAGE') FOR [DiscountType]
GO

ALTER TABLE [dbo].[Products] ADD  CONSTRAINT [DF_Products_DiscountAmount]  DEFAULT ((0.00)) FOR [DiscountAmount]
GO

ALTER TABLE [dbo].[Products] ADD  CONSTRAINT [DF_Products_DiscountIsActive]  DEFAULT ((1)) FOR [DiscountIsActive]
GO

ALTER TABLE [dbo].[Products] ADD  CONSTRAINT [DF_Products_PublicationStatus]  DEFAULT (N'Draft') FOR [PublicationStatus]
GO

ALTER TABLE [dbo].[Products]  WITH CHECK ADD CHECK  (([BasePrice]>=(0)))
GO

ALTER TABLE [dbo].[Products]  WITH CHECK ADD CHECK  (([DiscountPercentage]>=(0) AND [DiscountPercentage]<=(100)))
GO

ALTER TABLE [dbo].[Products]  WITH CHECK ADD  CONSTRAINT [CK_Products_PublicationStatus] CHECK  (([PublicationStatus]=N'Archived' OR [PublicationStatus]=N'Published' OR [PublicationStatus]=N'Draft'))
GO

ALTER TABLE [dbo].[Products] CHECK CONSTRAINT [CK_Products_PublicationStatus]
GO

-- Table: [dbo].[ProductColors]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[ProductColors](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[ProductId] [int] NOT NULL,
	[Color] [nvarchar](50) NOT NULL,
	[ColorHex] [nvarchar](255) NOT NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
	[ColorType] [nvarchar](20) NOT NULL,
	[GradientAngle] [int] NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY],
 CONSTRAINT [UQ_ProductColors_Product_Color] UNIQUE NONCLUSTERED 
(
	[ProductId] ASC,
	[Color] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

ALTER TABLE [dbo].[ProductColors] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

ALTER TABLE [dbo].[ProductColors] ADD  CONSTRAINT [DF_ProductColors_ColorType]  DEFAULT (N'SOLID') FOR [ColorType]
GO

ALTER TABLE [dbo].[ProductColors]  WITH CHECK ADD  CONSTRAINT [CK_ProductColors_ColorType] CHECK  (([ColorType]=N'LINEAR_GRADIENT' OR [ColorType]=N'SOLID'))
GO

ALTER TABLE [dbo].[ProductColors] CHECK CONSTRAINT [CK_ProductColors_ColorType]
GO

ALTER TABLE [dbo].[ProductColors]  WITH CHECK ADD  CONSTRAINT [CK_ProductColors_GradientAngle] CHECK  (([GradientAngle] IS NULL OR [GradientAngle]>=(0) AND [GradientAngle]<=(359)))
GO

ALTER TABLE [dbo].[ProductColors] CHECK CONSTRAINT [CK_ProductColors_GradientAngle]
GO

-- Table: [dbo].[ProductColorStops]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[ProductColorStops](
	[ProductColorId] [int] NOT NULL,
	[StopOrder] [tinyint] NOT NULL,
	[ColorHex] [nchar](7) NOT NULL,
 CONSTRAINT [PK_ProductColorStops] PRIMARY KEY CLUSTERED 
(
	[ProductColorId] ASC,
	[StopOrder] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

ALTER TABLE [dbo].[ProductColorStops]  WITH CHECK ADD CHECK  (([StopOrder]>=(1) AND [StopOrder]<=(4)))
GO

ALTER TABLE [dbo].[ProductColorStops]  WITH CHECK ADD  CONSTRAINT [CK_ProductColorStops_Hex] CHECK  (([ColorHex] like N'#[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]'))
GO

ALTER TABLE [dbo].[ProductColorStops] CHECK CONSTRAINT [CK_ProductColorStops_Hex]
GO

-- Table: [dbo].[ProductVariants]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[ProductVariants](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[SKU] [nvarchar](100) NOT NULL,
	[Size] [nvarchar](20) NOT NULL,
	[PriceAdjustment] [decimal](18, 2) NOT NULL,
	[IsActive] [bit] NOT NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
	[ProductColorId] [int] NOT NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY],
UNIQUE NONCLUSTERED 
(
	[SKU] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY],
 CONSTRAINT [UQ_ProductVariants_Color_Size] UNIQUE NONCLUSTERED 
(
	[ProductColorId] ASC,
	[Size] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

ALTER TABLE [dbo].[ProductVariants] ADD  DEFAULT ((0.00)) FOR [PriceAdjustment]
GO

ALTER TABLE [dbo].[ProductVariants] ADD  DEFAULT ((1)) FOR [IsActive]
GO

ALTER TABLE [dbo].[ProductVariants] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

-- Table: [dbo].[ProductGalleryImages]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[ProductGalleryImages](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[ProductId] [int] NOT NULL,
	[ImageUrl] [nvarchar](500) NOT NULL,
	[AltText] [nvarchar](200) NULL,
	[DisplayOrder] [int] NOT NULL,
	[IsActive] [bit] NOT NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
	[UpdatedAt] [datetime2](7) NULL,
 CONSTRAINT [PK_ProductGalleryImages] PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY],
 CONSTRAINT [UQ_ProductGalleryImages_Product_DisplayOrder] UNIQUE NONCLUSTERED 
(
	[ProductId] ASC,
	[DisplayOrder] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

ALTER TABLE [dbo].[ProductGalleryImages] ADD  CONSTRAINT [DF_ProductGalleryImages_IsActive]  DEFAULT ((1)) FOR [IsActive]
GO

ALTER TABLE [dbo].[ProductGalleryImages] ADD  CONSTRAINT [DF_ProductGalleryImages_CreatedAt]  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

ALTER TABLE [dbo].[ProductGalleryImages]  WITH CHECK ADD  CONSTRAINT [CK_ProductGalleryImages_DisplayOrder] CHECK  (([DisplayOrder]>=(1)))
GO

ALTER TABLE [dbo].[ProductGalleryImages] CHECK CONSTRAINT [CK_ProductGalleryImages_DisplayOrder]
GO

-- Table: [dbo].[ProductSpecificationValues]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[ProductSpecificationValues](
	[ProductId] [int] NOT NULL,
	[SpecificationId] [int] NOT NULL,
	[SpecificationValue] [nvarchar](1000) NOT NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
	[UpdatedAt] [datetime2](7) NULL,
 CONSTRAINT [PK_ProductSpecificationValues] PRIMARY KEY CLUSTERED 
(
	[ProductId] ASC,
	[SpecificationId] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

CREATE NONCLUSTERED INDEX [IX_ProductSpecificationValues_SpecificationId] ON [dbo].[ProductSpecificationValues]
(
	[SpecificationId] ASC,
	[ProductId] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

ALTER TABLE [dbo].[ProductSpecificationValues] ADD  CONSTRAINT [DF_ProductSpecificationValues_CreatedAt]  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

-- Table: [dbo].[Inventories]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[Inventories](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[VariantId] [int] NOT NULL,
	[CurrentStock] [int] NOT NULL,
	[ReservedStock] [int] NOT NULL,
	[ReorderPoint] [int] NOT NULL,
	[LastRestockedAt] [datetime2](7) NULL,
	[UpdatedAt] [datetime2](7) NOT NULL,
	[IsLowStock]  AS (case when ([CurrentStock]-[ReservedStock])<=[ReorderPoint] then (1) else (0) end) PERSISTED NOT NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY],
UNIQUE NONCLUSTERED 
(
	[VariantId] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

SET ARITHABORT ON
SET CONCAT_NULL_YIELDS_NULL ON
SET QUOTED_IDENTIFIER ON
SET ANSI_NULLS ON
SET ANSI_PADDING ON
SET ANSI_WARNINGS ON
SET NUMERIC_ROUNDABORT OFF
GO

CREATE NONCLUSTERED INDEX [IX_Inventories_IsLowStock] ON [dbo].[Inventories]
(
	[IsLowStock] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

ALTER TABLE [dbo].[Inventories] ADD  DEFAULT ((0)) FOR [ReservedStock]
GO

ALTER TABLE [dbo].[Inventories] ADD  DEFAULT ((3)) FOR [ReorderPoint]
GO

ALTER TABLE [dbo].[Inventories] ADD  DEFAULT (sysutcdatetime()) FOR [UpdatedAt]
GO

ALTER TABLE [dbo].[Inventories]  WITH CHECK ADD CHECK  (([CurrentStock]>=(0)))
GO

ALTER TABLE [dbo].[Inventories]  WITH CHECK ADD CHECK  (([ReorderPoint]>=(0)))
GO

ALTER TABLE [dbo].[Inventories]  WITH CHECK ADD CHECK  (([ReservedStock]>=(0)))
GO

ALTER TABLE [dbo].[Inventories]  WITH CHECK ADD  CONSTRAINT [CK_Inventories_ReservedWithinStock] CHECK  (([ReservedStock]<=[CurrentStock]))
GO

ALTER TABLE [dbo].[Inventories] CHECK CONSTRAINT [CK_Inventories_ReservedWithinStock]
GO

-- Table: [dbo].[StockAuditLogs]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[StockAuditLogs](
	[Id] [bigint] IDENTITY(1,1) NOT NULL,
	[VariantId] [int] NOT NULL,
	[UserId] [int] NULL,
	[ChangeType] [nvarchar](50) NOT NULL,
	[PreviousStock] [int] NOT NULL,
	[QuantityChanged] [int] NOT NULL,
	[ReferenceNumber] [nvarchar](100) NULL,
	[Notes] [nvarchar](500) NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
	[NewStock]  AS ([PreviousStock]+[QuantityChanged]) PERSISTED,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

CREATE NONCLUSTERED INDEX [IX_StockAuditLogs_VariantId_CreatedAt] ON [dbo].[StockAuditLogs]
(
	[VariantId] ASC,
	[CreatedAt] DESC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

ALTER TABLE [dbo].[StockAuditLogs] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

ALTER TABLE [dbo].[StockAuditLogs]  WITH CHECK ADD  CONSTRAINT [CK_StockAuditLogs_ChangeType] CHECK  (([ChangeType]=N'RETURN' OR [ChangeType]=N'ADJUSTMENT' OR [ChangeType]=N'RESTOCK' OR [ChangeType]=N'INSTORE_SALE' OR [ChangeType]=N'ONLINE_SALE'))
GO

ALTER TABLE [dbo].[StockAuditLogs] CHECK CONSTRAINT [CK_StockAuditLogs_ChangeType]
GO

ALTER TABLE [dbo].[StockAuditLogs]  WITH CHECK ADD  CONSTRAINT [CK_StockAuditLogs_StockNonnegative] CHECK  (([PreviousStock]>=(0) AND [NewStock]>=(0)))
GO

ALTER TABLE [dbo].[StockAuditLogs] CHECK CONSTRAINT [CK_StockAuditLogs_StockNonnegative]
GO

-- Table: [dbo].[RestockAlerts]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[RestockAlerts](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[InventoryId] [int] NOT NULL,
	[Severity] [nvarchar](20) NOT NULL,
	[IsDismissed] [bit] NOT NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
	[DismissedAt] [datetime2](7) NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

CREATE UNIQUE NONCLUSTERED INDEX [UX_RestockAlerts_OpenInventory] ON [dbo].[RestockAlerts]
(
	[InventoryId] ASC
)
WHERE ([IsDismissed]=(0))
WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, IGNORE_DUP_KEY = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

ALTER TABLE [dbo].[RestockAlerts] ADD  DEFAULT ((0)) FOR [IsDismissed]
GO

ALTER TABLE [dbo].[RestockAlerts] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

ALTER TABLE [dbo].[RestockAlerts]  WITH CHECK ADD  CONSTRAINT [CK_RestockAlerts_Severity] CHECK  (([Severity]=N'CRITICAL_ZERO' OR [Severity]=N'LOW_STOCK'))
GO

ALTER TABLE [dbo].[RestockAlerts] CHECK CONSTRAINT [CK_RestockAlerts_Severity]
GO

-- Table: [dbo].[Vouchers]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[Vouchers](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[Code] [nvarchar](30) NOT NULL,
	[DiscountType] [nvarchar](20) NOT NULL,
	[DiscountValue] [decimal](18, 2) NOT NULL,
	[MinimumSpend] [decimal](18, 2) NOT NULL,
	[ExpiresAt] [datetime2](7) NULL,
	[UsageLimit] [int] NULL,
	[IsActive] [bit] NOT NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
	[UpdatedAt] [datetime2](7) NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY],
UNIQUE NONCLUSTERED 
(
	[Code] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

ALTER TABLE [dbo].[Vouchers] ADD  DEFAULT ((0)) FOR [MinimumSpend]
GO

ALTER TABLE [dbo].[Vouchers] ADD  DEFAULT ((1)) FOR [IsActive]
GO

ALTER TABLE [dbo].[Vouchers] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

ALTER TABLE [dbo].[Vouchers]  WITH CHECK ADD  CONSTRAINT [CK_Vouchers_Code] CHECK  ((len([Code])>=(3) AND len([Code])<=(30) AND NOT ([Code]) collate Latin1_General_100_BIN2 like N'%[^A-Z0-9-]%'))
GO

ALTER TABLE [dbo].[Vouchers] CHECK CONSTRAINT [CK_Vouchers_Code]
GO

ALTER TABLE [dbo].[Vouchers]  WITH CHECK ADD  CONSTRAINT [CK_Vouchers_Discount] CHECK  (([DiscountType]=N'FREE_SHIPPING' AND [DiscountValue]>=(0) OR [DiscountValue]>(0) AND ([DiscountType]=N'FIXED_AMOUNT' OR [DiscountType]=N'PERCENTAGE' AND [DiscountValue]<=(100))))
GO

ALTER TABLE [dbo].[Vouchers] CHECK CONSTRAINT [CK_Vouchers_Discount]
GO

ALTER TABLE [dbo].[Vouchers]  WITH CHECK ADD  CONSTRAINT [CK_Vouchers_Limits] CHECK  (([MinimumSpend]>=(0) AND ([UsageLimit] IS NULL OR [UsageLimit]>(0))))
GO

ALTER TABLE [dbo].[Vouchers] CHECK CONSTRAINT [CK_Vouchers_Limits]
GO

-- Table: [dbo].[Orders]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[Orders](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[OrderNumber] [nvarchar](50) NOT NULL,
	[UserId] [int] NULL,
	[CustomerName] [nvarchar](100) NOT NULL,
	[CustomerEmail] [nvarchar](256) NOT NULL,
	[CustomerPhone] [nvarchar](30) NOT NULL,
	[OrderSource] [nvarchar](30) NOT NULL,
	[Status] [nvarchar](50) NOT NULL,
	[Subtotal] [decimal](18, 2) NOT NULL,
	[DiscountAmount] [decimal](18, 2) NOT NULL,
	[Notes] [nvarchar](500) NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
	[UpdatedAt] [datetime2](7) NULL,
	[ShippingMethod] [nvarchar](50) NOT NULL,
	[ShippingFee] [decimal](18, 2) NOT NULL,
	[ShippingRegion] [nvarchar](100) NULL,
	[ShippingAddress] [nvarchar](300) NULL,
	[ShippingBarangay] [nvarchar](100) NULL,
	[ShippingCity] [nvarchar](100) NULL,
	[ShippingProvince] [nvarchar](100) NULL,
	[ShippingPostalCode] [nvarchar](20) NULL,
	[Courier] [nvarchar](50) NULL,
	[TrackingNumber] [nvarchar](100) NULL,
	[DeliveryNotes] [nvarchar](500) NULL,
	[TotalAmount]  AS (CONVERT([decimal](18,2),([Subtotal]-[DiscountAmount])+[ShippingFee])) PERSISTED,
	[VoucherCode] [nvarchar](30) NULL,
	[CashTendered] [decimal](18, 2) NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY],
UNIQUE NONCLUSTERED 
(
	[OrderNumber] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

CREATE NONCLUSTERED INDEX [IX_Orders_CreatedAt] ON [dbo].[Orders]
(
	[CreatedAt] DESC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

SET ANSI_PADDING ON
GO

CREATE NONCLUSTERED INDEX [IX_Orders_Status] ON [dbo].[Orders]
(
	[Status] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

CREATE NONCLUSTERED INDEX [IX_Orders_UserId] ON [dbo].[Orders]
(
	[UserId] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

ALTER TABLE [dbo].[Orders] ADD  DEFAULT ((0.00)) FOR [DiscountAmount]
GO

ALTER TABLE [dbo].[Orders] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

ALTER TABLE [dbo].[Orders] ADD  CONSTRAINT [DF_Orders_ShippingMethod]  DEFAULT ('Pickup') FOR [ShippingMethod]
GO

ALTER TABLE [dbo].[Orders] ADD  CONSTRAINT [DF_Orders_ShippingFee]  DEFAULT ((0.00)) FOR [ShippingFee]
GO

ALTER TABLE [dbo].[Orders]  WITH CHECK ADD CHECK  (([DiscountAmount]>=(0)))
GO

ALTER TABLE [dbo].[Orders]  WITH CHECK ADD CHECK  (([Subtotal]>=(0)))
GO

ALTER TABLE [dbo].[Orders]  WITH CHECK ADD  CONSTRAINT [CK_Orders_Amounts] CHECK  (([DiscountAmount]<=[Subtotal]))
GO

ALTER TABLE [dbo].[Orders] CHECK CONSTRAINT [CK_Orders_Amounts]
GO

ALTER TABLE [dbo].[Orders]  WITH CHECK ADD  CONSTRAINT [CK_Orders_Source] CHECK  (([OrderSource]=N'INSTORE_POS' OR [OrderSource]=N'ONLINE'))
GO

ALTER TABLE [dbo].[Orders] CHECK CONSTRAINT [CK_Orders_Source]
GO

ALTER TABLE [dbo].[Orders]  WITH CHECK ADD  CONSTRAINT [CK_Orders_Status] CHECK  (([Status]=N'Cancelled' OR [Status]=N'Completed' OR [Status]=N'Delivered' OR [Status]=N'Shipped' OR [Status]=N'ReadyForPickup' OR [Status]=N'Processing' OR [Status]=N'PendingPayment'))
GO

ALTER TABLE [dbo].[Orders] CHECK CONSTRAINT [CK_Orders_Status]
GO

-- Table: [dbo].[OrderItems]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[OrderItems](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[OrderId] [int] NOT NULL,
	[VariantId] [int] NOT NULL,
	[Quantity] [int] NOT NULL,
	[UnitPrice] [decimal](18, 2) NOT NULL,
	[TotalPrice]  AS (CONVERT([decimal](18,2),[Quantity]*[UnitPrice])) PERSISTED,
	[ProductName] [nvarchar](200) NULL,
	[SKU] [nvarchar](100) NULL,
	[ColorName] [nvarchar](100) NULL,
	[Size] [nvarchar](20) NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

CREATE NONCLUSTERED INDEX [IX_OrderItems_OrderId] ON [dbo].[OrderItems]
(
	[OrderId] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

CREATE NONCLUSTERED INDEX [IX_OrderItems_VariantId_OrderId] ON [dbo].[OrderItems]
(
	[VariantId] ASC,
	[OrderId] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

ALTER TABLE [dbo].[OrderItems]  WITH CHECK ADD CHECK  (([Quantity]>(0)))
GO

ALTER TABLE [dbo].[OrderItems]  WITH CHECK ADD CHECK  (([UnitPrice]>=(0)))
GO

-- Table: [dbo].[Payments]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[Payments](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[OrderId] [int] NOT NULL,
	[PaymentGateway] [nvarchar](50) NOT NULL,
	[GatewayReference] [nvarchar](100) NULL,
	[Amount] [decimal](18, 2) NOT NULL,
	[Status] [nvarchar](50) NOT NULL,
	[PaidAt] [datetime2](7) NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

CREATE NONCLUSTERED INDEX [IX_Payments_OrderId] ON [dbo].[Payments]
(
	[OrderId] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

SET ANSI_PADDING ON
GO

CREATE UNIQUE NONCLUSTERED INDEX [UX_Payments_GatewayReference] ON [dbo].[Payments]
(
	[PaymentGateway] ASC,
	[GatewayReference] ASC
)
WHERE ([GatewayReference] IS NOT NULL)
WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, IGNORE_DUP_KEY = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

ALTER TABLE [dbo].[Payments] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

ALTER TABLE [dbo].[Payments]  WITH CHECK ADD CHECK  (([Amount]>=(0)))
GO

ALTER TABLE [dbo].[Payments]  WITH CHECK ADD  CONSTRAINT [CK_Payments_Gateway] CHECK  (([PaymentGateway]=N'CashOnDelivery' OR [PaymentGateway]=N'Card_POS' OR [PaymentGateway]=N'Cash' OR [PaymentGateway]=N'HitPay'))
GO

ALTER TABLE [dbo].[Payments] CHECK CONSTRAINT [CK_Payments_Gateway]
GO

ALTER TABLE [dbo].[Payments]  WITH CHECK ADD  CONSTRAINT [CK_Payments_Status] CHECK  (([Status]=N'Cancelled' OR [Status]=N'Refunded' OR [Status]=N'Failed' OR [Status]=N'Completed' OR [Status]=N'Pending'))
GO

ALTER TABLE [dbo].[Payments] CHECK CONSTRAINT [CK_Payments_Status]
GO

-- Table: [dbo].[ReturnRequests]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

-- =====================================================================================
-- SECTION: SEQUENCES
-- =====================================================================================
IF OBJECT_ID(N'dbo.Seq_RmaNumber', N'SO') IS NULL
BEGIN
    CREATE SEQUENCE dbo.Seq_RmaNumber START WITH 1000 INCREMENT BY 1 MINVALUE 1;
END;
GO
CREATE TABLE [dbo].[ReturnRequests](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[RmaNumber] [nvarchar](30) NOT NULL,
	[OrderId] [int] NOT NULL,
	[OrderItemId] [int] NOT NULL,
	[UserId] [int] NULL,
	[RequestType] [nvarchar](20) NOT NULL,
	[Reason] [nvarchar](50) NOT NULL,
	[ExchangeVariantId] [int] NULL,
	[CustomerNotes] [nvarchar](1000) NULL,
	[Status] [nvarchar](30) NOT NULL,
	[ResolutionType] [nvarchar](30) NULL,
	[RefundAmount] [decimal](18, 2) NULL,
	[Restocked] [bit] NOT NULL,
	[AdminNotes] [nvarchar](1000) NULL,
	[ProcessedBy] [int] NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
	[UpdatedAt] [datetime2](7) NOT NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY],
UNIQUE NONCLUSTERED 
(
	[RmaNumber] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

CREATE NONCLUSTERED INDEX [IX_ReturnRequests_CreatedAt] ON [dbo].[ReturnRequests]
(
	[CreatedAt] DESC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

CREATE NONCLUSTERED INDEX [IX_ReturnRequests_OrderId] ON [dbo].[ReturnRequests]
(
	[OrderId] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

SET ANSI_PADDING ON
GO

CREATE NONCLUSTERED INDEX [IX_ReturnRequests_Status] ON [dbo].[ReturnRequests]
(
	[Status] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

CREATE NONCLUSTERED INDEX [IX_ReturnRequests_UserId] ON [dbo].[ReturnRequests]
(
	[UserId] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

CREATE UNIQUE NONCLUSTERED INDEX [UX_ReturnRequests_ActiveItem] ON [dbo].[ReturnRequests]
(
	[OrderItemId] ASC
)
WHERE ([Status]<>N'Rejected' AND [Status]<>N'Cancelled')
WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, IGNORE_DUP_KEY = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

ALTER TABLE [dbo].[ReturnRequests] ADD  DEFAULT (N'Pending') FOR [Status]
GO

ALTER TABLE [dbo].[ReturnRequests] ADD  DEFAULT ((0)) FOR [Restocked]
GO

ALTER TABLE [dbo].[ReturnRequests] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

ALTER TABLE [dbo].[ReturnRequests] ADD  DEFAULT (sysutcdatetime()) FOR [UpdatedAt]
GO

ALTER TABLE [dbo].[ReturnRequests]  WITH CHECK ADD  CONSTRAINT [CK_ReturnRequests_RequestType] CHECK  (([RequestType]=N'EXCHANGE' OR [RequestType]=N'RETURN'))
GO

ALTER TABLE [dbo].[ReturnRequests] CHECK CONSTRAINT [CK_ReturnRequests_RequestType]
GO

ALTER TABLE [dbo].[ReturnRequests]  WITH CHECK ADD  CONSTRAINT [CK_ReturnRequests_Status] CHECK  (([Status]=N'Cancelled' OR [Status]=N'Completed' OR [Status]=N'Received' OR [Status]=N'Rejected' OR [Status]=N'Approved' OR [Status]=N'Pending'))
GO

ALTER TABLE [dbo].[ReturnRequests] CHECK CONSTRAINT [CK_ReturnRequests_Status]
GO

-- Table: [dbo].[VoucherRedemptions]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[VoucherRedemptions](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[VoucherId] [int] NOT NULL,
	[OrderId] [int] NOT NULL,
	[DiscountAmount] [decimal](18, 2) NOT NULL,
	[ReleasedAt] [datetime2](7) NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
	[UpdatedAt] [datetime2](7) NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY],
UNIQUE NONCLUSTERED 
(
	[OrderId] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

CREATE NONCLUSTERED INDEX [IX_VoucherRedemptions_Usage] ON [dbo].[VoucherRedemptions]
(
	[VoucherId] ASC,
	[ReleasedAt] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

ALTER TABLE [dbo].[VoucherRedemptions] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

ALTER TABLE [dbo].[VoucherRedemptions]  WITH CHECK ADD CHECK  (([DiscountAmount]>=(0)))
GO

-- Table: [dbo].[ProductReviews]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[ProductReviews](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[ProductId] [int] NOT NULL,
	[UserId] [int] NULL,
	[OrderId] [int] NULL,
	[ReviewerName] [nvarchar](100) NOT NULL,
	[Rating] [int] NOT NULL,
	[Title] [nvarchar](150) NULL,
	[Comment] [nvarchar](max) NOT NULL,
	[IsVerifiedPurchase] [bit] NOT NULL,
	[IsHidden] [bit] NOT NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY] TEXTIMAGE_ON [PRIMARY]
GO

CREATE NONCLUSTERED INDEX [IX_ProductReviews_ProductId_CreatedAt] ON [dbo].[ProductReviews]
(
	[ProductId] ASC,
	[CreatedAt] DESC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

ALTER TABLE [dbo].[ProductReviews] ADD  DEFAULT ((0)) FOR [IsVerifiedPurchase]
GO

ALTER TABLE [dbo].[ProductReviews] ADD  DEFAULT ((0)) FOR [IsHidden]
GO

ALTER TABLE [dbo].[ProductReviews] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

ALTER TABLE [dbo].[ProductReviews]  WITH CHECK ADD CHECK  (([Rating]>=(1) AND [Rating]<=(5)))
GO

ALTER TABLE [dbo].[ProductReviews]  WITH CHECK ADD  CONSTRAINT [CK_ProductReviews_VerifiedLink] CHECK  (([IsVerifiedPurchase]=(0) OR [OrderId] IS NOT NULL))
GO

ALTER TABLE [dbo].[ProductReviews] CHECK CONSTRAINT [CK_ProductReviews_VerifiedLink]
GO

-- Table: [dbo].[ReviewReports]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[ReviewReports](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[ReviewId] [int] NOT NULL,
	[UserId] [int] NULL,
	[IpAddress] [nvarchar](45) NULL,
	[Reason] [nvarchar](50) NOT NULL,
	[Notes] [nvarchar](255) NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

CREATE NONCLUSTERED INDEX [IX_ReviewReports_ReviewId] ON [dbo].[ReviewReports]
(
	[ReviewId] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

CREATE UNIQUE NONCLUSTERED INDEX [UX_ReviewReports_Review_User] ON [dbo].[ReviewReports]
(
	[ReviewId] ASC,
	[UserId] ASC
)
WHERE ([UserId] IS NOT NULL)
WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, IGNORE_DUP_KEY = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

ALTER TABLE [dbo].[ReviewReports] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

ALTER TABLE [dbo].[ReviewReports]  WITH CHECK ADD  CONSTRAINT [CK_ReviewReports_Reason] CHECK  (([Reason]=N'FAKE' OR [Reason]=N'IRRELEVANT' OR [Reason]=N'OFFENSIVE' OR [Reason]=N'SPAM'))
GO

ALTER TABLE [dbo].[ReviewReports] CHECK CONSTRAINT [CK_ReviewReports_Reason]
GO

-- Table: [dbo].[CartItems]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[CartItems](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[UserId] [int] NOT NULL,
	[VariantId] [int] NOT NULL,
	[Quantity] [int] NOT NULL,
	[IsSelected] [bit] NOT NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
	[UpdatedAt] [datetime2](7) NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY],
 CONSTRAINT [UQ_CartItems_UserVariant] UNIQUE NONCLUSTERED 
(
	[UserId] ASC,
	[VariantId] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

ALTER TABLE [dbo].[CartItems] ADD  DEFAULT ((1)) FOR [IsSelected]
GO

ALTER TABLE [dbo].[CartItems] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

ALTER TABLE [dbo].[CartItems]  WITH CHECK ADD CHECK  (([Quantity]>=(1) AND [Quantity]<=(9999)))
GO

-- Table: [dbo].[Favorites]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[Favorites](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[UserId] [int] NOT NULL,
	[ProductId] [int] NOT NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
	[UpdatedAt] [datetime2](7) NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY],
 CONSTRAINT [UQ_Favorites_UserProduct] UNIQUE NONCLUSTERED 
(
	[UserId] ASC,
	[ProductId] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY]
GO

ALTER TABLE [dbo].[Favorites] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

-- Table: [dbo].[Faqs]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[Faqs](
	[Id] [int] IDENTITY(1,1) NOT NULL,
	[ProductId] [int] NULL,
	[Question] [nvarchar](300) NOT NULL,
	[Answer] [nvarchar](max) NOT NULL,
	[DisplayOrder] [int] NOT NULL,
	[IsActive] [bit] NOT NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY] TEXTIMAGE_ON [PRIMARY]
GO

CREATE NONCLUSTERED INDEX [IX_Faqs_DisplayOrder] ON [dbo].[Faqs]
(
	[DisplayOrder] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

CREATE NONCLUSTERED INDEX [IX_Faqs_ProductId] ON [dbo].[Faqs]
(
	[ProductId] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

ALTER TABLE [dbo].[Faqs] ADD  DEFAULT ((0)) FOR [DisplayOrder]
GO

ALTER TABLE [dbo].[Faqs] ADD  DEFAULT ((1)) FOR [IsActive]
GO

ALTER TABLE [dbo].[Faqs] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

-- Table: [dbo].[HitPayWebhookLogs]
SET ANSI_NULLS ON
GO

SET QUOTED_IDENTIFIER ON
GO

CREATE TABLE [dbo].[HitPayWebhookLogs](
	[Id] [bigint] IDENTITY(1,1) NOT NULL,
	[HitPayPaymentId] [nvarchar](100) NULL,
	[ReferenceNumber] [nvarchar](100) NULL,
	[RawPayload] [nvarchar](max) NOT NULL,
	[SignatureReceived] [nvarchar](256) NULL,
	[IsSignatureValid] [bit] NOT NULL,
	[ProcessingStatus] [nvarchar](50) NOT NULL,
	[ErrorMessage] [nvarchar](1000) NULL,
	[CreatedAt] [datetime2](7) NOT NULL,
PRIMARY KEY CLUSTERED 
(
	[Id] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, IGNORE_DUP_KEY = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
) ON [PRIMARY] TEXTIMAGE_ON [PRIMARY]
GO

SET ANSI_PADDING ON
GO

CREATE NONCLUSTERED INDEX [IX_HitPayWebhookLogs_ReferenceNumber] ON [dbo].[HitPayWebhookLogs]
(
	[ReferenceNumber] ASC
)WITH (PAD_INDEX = OFF, STATISTICS_NORECOMPUTE = OFF, SORT_IN_TEMPDB = OFF, DROP_EXISTING = OFF, ONLINE = OFF, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON, OPTIMIZE_FOR_SEQUENTIAL_KEY = OFF) ON [PRIMARY]
GO

ALTER TABLE [dbo].[HitPayWebhookLogs] ADD  DEFAULT (sysutcdatetime()) FOR [CreatedAt]
GO

ALTER TABLE [dbo].[HitPayWebhookLogs]  WITH CHECK ADD  CONSTRAINT [CK_HitPayWebhookLogs_ProcessingStatus] CHECK  (([ProcessingStatus]=N'Duplicate' OR [ProcessingStatus]=N'Rejected' OR [ProcessingStatus]=N'Processed'))
GO

ALTER TABLE [dbo].[HitPayWebhookLogs] CHECK CONSTRAINT [CK_HitPayWebhookLogs_ProcessingStatus]
GO

-- =====================================================================================
-- SECTION 4: LOOKUP DATA

SET IDENTITY_INSERT dbo.[Roles] ON;
INSERT INTO dbo.[Roles] ([Id], [Name], [Description], [CreatedAt]) VALUES
  (1, N'Admin', N'Full administrative and reporting access', N'2026-09-27 02:59:06.4211106'),
  (2, N'Staff', N'Inventory operations, order fulfillment, and walk-in sales', N'2026-09-27 02:59:06.4211106'),
  (3, N'Customer', N'Online storefront registered shopper', N'2026-09-27 02:59:06.4211106');
SET IDENTITY_INSERT dbo.[Roles] OFF;
GO

SET IDENTITY_INSERT dbo.[Categories] ON;
INSERT INTO dbo.[Categories] ([Id], [Name], [Slug], [Description], [DisplayOrder], [IsActive], [CreatedAt]) VALUES
  (1, N'Full Face', N'full-face', N'Maximum protection racing and street helmets with chin bar coverage.', 1, 1, N'2026-09-27 02:59:06.4221107'),
  (2, N'Modular', N'modular', N'Flip-up chin bar helmets combining full-face safety with open-face convenience.', 2, 1, N'2026-09-27 02:59:06.4221107'),
  (3, N'Open Face / Urban', N'open-face-urban', N'Retro and commuter classic helmets offering wide peripheral vision.', 3, 1, N'2026-09-27 02:59:06.4221107'),
  (4, N'Off-Road / Motocross', N'off-road-motocross', N'High-ventilation dirt and motocross helmets with extended sun visor and roost guard.', 4, 1, N'2026-09-27 02:59:06.4221107'),
  (5, N'Dual Sport / Adventure', N'dual-sport-adventure', N'Versatile hybrid helmets engineered for tarmac touring and rugged trails.', 5, 1, N'2026-09-27 02:59:06.4221107');
SET IDENTITY_INSERT dbo.[Categories] OFF;
GO

SET IDENTITY_INSERT dbo.[Brands] ON;
INSERT INTO dbo.[Brands] ([Id], [Name], [LogoUrl], [Website], [IsActive], [CreatedAt]) VALUES
  (1, N'Shoei', N'/Content/images/shoei.png', N'https://www.shoei-helmets.com', 1, N'2026-09-27 02:59:06.4221107'),
  (2, N'AGV', N'/Content/images/agv.png', N'https://www.agv.com', 1, N'2026-09-27 02:59:06.4221107'),
  (7, N'HNJ', N'/Content/images/hnj.png', N'https://www.hnjhelmets.com', 1, N'2026-09-27 02:59:06.4221107'),
  (8, N'Gille', N'/Content/images/gille.png', NULL, 1, N'2026-09-27 08:53:03.8273510'),
  (9, N'Zebra', N'/Content/images/zebra.png', NULL, 1, N'2026-09-27 08:53:03.8273510');
SET IDENTITY_INSERT dbo.[Brands] OFF;
GO

SET IDENTITY_INSERT dbo.[SpecificationDefinitions] ON;
INSERT INTO dbo.[SpecificationDefinitions] ([Id], [SpecificationKey], [DisplayName], [IsActive], [CreatedAt], [UpdatedAt]) VALUES
  (1, N'helmet_type', N'Helmet Type', 1, N'2026-09-27 13:57:50.4094414', NULL),
  (2, N'visible_finish', N'Visible Finish', 1, N'2026-09-27 13:57:50.4094414', NULL),
  (3, N'visor_style', N'Visor Style', 1, N'2026-09-27 13:57:50.4094414', NULL),
  (4, N'retention_system', N'Retention System', 1, N'2026-09-30 08:48:49.5650439', NULL),
  (5, N'safety_certifications', N'Safety Certifications', 1, N'2026-09-30 08:48:49.5650439', NULL),
  (6, N'shell_material', N'Shell Material', 1, N'2026-09-30 08:48:49.5650439', NULL),
  (7, N'weight', N'Weight', 1, N'2026-09-30 08:48:49.5650439', NULL),
  (8, N'custom_pinlock', N'Custom Pinlock', 1, N'2026-10-03 06:40:29.6248093', NULL),
  (9, N'save_verification', N'Save verification', 1, N'2026-10-03 08:34:00.8463033', NULL),
  (11, N'ventilation', N'Ventilation', 1, N'2026-10-04 07:15:44.1032162', NULL),
  (12, N'interior_liner', N'Interior Liner', 1, N'2026-10-04 07:15:44.1042162', NULL),
  (13, N'comm_ready', N'Intercom Compatibility', 1, N'2026-10-04 07:15:44.1042162', NULL),
  (14, N'visor', N'Visor System', 1, N'2026-10-07 09:25:56.6879924', NULL);
SET IDENTITY_INSERT dbo.[SpecificationDefinitions] OFF;
GO

INSERT INTO dbo.[CategorySpecifications] ([CategoryId], [SpecificationId], [DisplayOrder], [IsRequired], [CreatedAt]) VALUES
  (1, 1, 10, 0, N'2026-09-27 13:57:50.4204404'),
  (1, 2, 20, 0, N'2026-09-27 13:57:50.4204404'),
  (1, 3, 30, 0, N'2026-09-27 13:57:50.4204404'),
  (1, 4, 4, 0, N'2026-10-02 03:42:54.9796277'),
  (1, 5, 2, 0, N'2026-09-30 09:05:49.0463337'),
  (1, 6, 1, 0, N'2026-09-30 09:05:49.0463337'),
  (1, 7, 3, 0, N'2026-09-30 09:05:49.0463337'),
  (1, 8, 5, 0, N'2026-10-03 06:40:29.6463973'),
  (2, 1, 10, 0, N'2026-09-27 13:57:50.4204404'),
  (2, 2, 20, 0, N'2026-09-27 13:57:50.4204404'),
  (2, 3, 30, 0, N'2026-09-27 13:57:50.4204404'),
  (2, 4, 4, 0, N'2026-09-30 08:48:49.5720546'),
  (2, 5, 2, 0, N'2026-09-30 08:48:49.5720546'),
  (2, 6, 1, 0, N'2026-09-30 08:48:49.5720546'),
  (2, 7, 3, 0, N'2026-09-30 08:48:49.5720546'),
  (2, 9, 2, 0, N'2026-10-03 08:34:00.8561340'),
  (3, 1, 10, 0, N'2026-09-27 13:57:50.4204404'),
  (3, 2, 20, 0, N'2026-09-27 13:57:50.4204404'),
  (3, 3, 30, 0, N'2026-09-27 13:57:50.4204404'),
  (3, 5, 2, 0, N'2026-10-07 09:25:56.6970069'),
  (3, 6, 1, 0, N'2026-10-07 09:25:56.6970069'),
  (3, 7, 3, 0, N'2026-10-07 09:25:56.6970069'),
  (3, 14, 4, 0, N'2026-10-07 09:25:56.6970069'),
  (5, 1, 10, 0, N'2026-09-27 13:57:50.4204404'),
  (5, 2, 20, 0, N'2026-09-27 13:57:50.4204404'),
  (5, 3, 30, 0, N'2026-09-27 13:57:50.4204404');
GO

-- SECTION 5: FOREIGN KEY CONSTRAINTS
-- =====================================================================================
-- Foreign Keys for [dbo].[Users]
ALTER TABLE [dbo].[Users]  WITH CHECK ADD  CONSTRAINT [FK_Users_Roles] FOREIGN KEY([RoleId])
REFERENCES [dbo].[Roles] ([Id])
ALTER TABLE [dbo].[Users] CHECK CONSTRAINT [FK_Users_Roles]
GO

-- Foreign Keys for [dbo].[UserAddresses]
ALTER TABLE [dbo].[UserAddresses]  WITH CHECK ADD  CONSTRAINT [FK_UserAddresses_Users] FOREIGN KEY([UserId])
REFERENCES [dbo].[Users] ([Id])
ON DELETE CASCADE
ALTER TABLE [dbo].[UserAddresses] CHECK CONSTRAINT [FK_UserAddresses_Users]
GO

-- Foreign Keys for [dbo].[CategorySpecifications]
ALTER TABLE [dbo].[CategorySpecifications]  WITH CHECK ADD  CONSTRAINT [FK_CategorySpecifications_Categories] FOREIGN KEY([CategoryId])
REFERENCES [dbo].[Categories] ([Id])
ALTER TABLE [dbo].[CategorySpecifications] CHECK CONSTRAINT [FK_CategorySpecifications_Categories]
ALTER TABLE [dbo].[CategorySpecifications]  WITH CHECK ADD  CONSTRAINT [FK_CategorySpecifications_Definitions] FOREIGN KEY([SpecificationId])
REFERENCES [dbo].[SpecificationDefinitions] ([Id])
ALTER TABLE [dbo].[CategorySpecifications] CHECK CONSTRAINT [FK_CategorySpecifications_Definitions]
GO

-- Foreign Keys for [dbo].[Products]
ALTER TABLE [dbo].[Products]  WITH CHECK ADD  CONSTRAINT [FK_Products_Brands] FOREIGN KEY([BrandId])
REFERENCES [dbo].[Brands] ([Id])
ALTER TABLE [dbo].[Products] CHECK CONSTRAINT [FK_Products_Brands]
ALTER TABLE [dbo].[Products]  WITH CHECK ADD  CONSTRAINT [FK_Products_Categories] FOREIGN KEY([CategoryId])
REFERENCES [dbo].[Categories] ([Id])
ALTER TABLE [dbo].[Products] CHECK CONSTRAINT [FK_Products_Categories]
GO

-- Foreign Keys for [dbo].[ProductColors]
ALTER TABLE [dbo].[ProductColors]  WITH CHECK ADD  CONSTRAINT [FK_ProductColors_Products] FOREIGN KEY([ProductId])
REFERENCES [dbo].[Products] ([Id])
ALTER TABLE [dbo].[ProductColors] CHECK CONSTRAINT [FK_ProductColors_Products]
GO

-- Foreign Keys for [dbo].[ProductColorStops]
ALTER TABLE [dbo].[ProductColorStops]  WITH CHECK ADD  CONSTRAINT [FK_ProductColorStops_ProductColors] FOREIGN KEY([ProductColorId])
REFERENCES [dbo].[ProductColors] ([Id])
ON DELETE CASCADE
ALTER TABLE [dbo].[ProductColorStops] CHECK CONSTRAINT [FK_ProductColorStops_ProductColors]
GO

-- Foreign Keys for [dbo].[ProductVariants]
ALTER TABLE [dbo].[ProductVariants]  WITH CHECK ADD  CONSTRAINT [FK_ProductVariants_ProductColors] FOREIGN KEY([ProductColorId])
REFERENCES [dbo].[ProductColors] ([Id])
ALTER TABLE [dbo].[ProductVariants] CHECK CONSTRAINT [FK_ProductVariants_ProductColors]
GO

-- Foreign Keys for [dbo].[ProductGalleryImages]
ALTER TABLE [dbo].[ProductGalleryImages]  WITH CHECK ADD  CONSTRAINT [FK_ProductGalleryImages_Products] FOREIGN KEY([ProductId])
REFERENCES [dbo].[Products] ([Id])
ALTER TABLE [dbo].[ProductGalleryImages] CHECK CONSTRAINT [FK_ProductGalleryImages_Products]
GO

-- Foreign Keys for [dbo].[ProductSpecificationValues]
ALTER TABLE [dbo].[ProductSpecificationValues]  WITH CHECK ADD  CONSTRAINT [FK_ProductSpecificationValues_Definitions] FOREIGN KEY([SpecificationId])
REFERENCES [dbo].[SpecificationDefinitions] ([Id])
ALTER TABLE [dbo].[ProductSpecificationValues] CHECK CONSTRAINT [FK_ProductSpecificationValues_Definitions]
ALTER TABLE [dbo].[ProductSpecificationValues]  WITH CHECK ADD  CONSTRAINT [FK_ProductSpecificationValues_Products] FOREIGN KEY([ProductId])
REFERENCES [dbo].[Products] ([Id])
ALTER TABLE [dbo].[ProductSpecificationValues] CHECK CONSTRAINT [FK_ProductSpecificationValues_Products]
GO

-- Foreign Keys for [dbo].[Inventories]
ALTER TABLE [dbo].[Inventories]  WITH CHECK ADD  CONSTRAINT [FK_Inventories_ProductVariants] FOREIGN KEY([VariantId])
REFERENCES [dbo].[ProductVariants] ([Id])
ALTER TABLE [dbo].[Inventories] CHECK CONSTRAINT [FK_Inventories_ProductVariants]
GO

-- Foreign Keys for [dbo].[StockAuditLogs]
ALTER TABLE [dbo].[StockAuditLogs]  WITH CHECK ADD  CONSTRAINT [FK_StockAuditLogs_ProductVariants] FOREIGN KEY([VariantId])
REFERENCES [dbo].[ProductVariants] ([Id])
ALTER TABLE [dbo].[StockAuditLogs] CHECK CONSTRAINT [FK_StockAuditLogs_ProductVariants]
ALTER TABLE [dbo].[StockAuditLogs]  WITH CHECK ADD  CONSTRAINT [FK_StockAuditLogs_Users] FOREIGN KEY([UserId])
REFERENCES [dbo].[Users] ([Id])
ALTER TABLE [dbo].[StockAuditLogs] CHECK CONSTRAINT [FK_StockAuditLogs_Users]
GO

-- Foreign Keys for [dbo].[RestockAlerts]
ALTER TABLE [dbo].[RestockAlerts]  WITH CHECK ADD  CONSTRAINT [FK_RestockAlerts_Inventories] FOREIGN KEY([InventoryId])
REFERENCES [dbo].[Inventories] ([Id])
ALTER TABLE [dbo].[RestockAlerts] CHECK CONSTRAINT [FK_RestockAlerts_Inventories]
GO

-- Foreign Keys for [dbo].[Orders]
ALTER TABLE [dbo].[Orders]  WITH CHECK ADD  CONSTRAINT [FK_Orders_Users] FOREIGN KEY([UserId])
REFERENCES [dbo].[Users] ([Id])
ALTER TABLE [dbo].[Orders] CHECK CONSTRAINT [FK_Orders_Users]
GO

-- Foreign Keys for [dbo].[OrderItems]
ALTER TABLE [dbo].[OrderItems]  WITH CHECK ADD  CONSTRAINT [FK_OrderItems_Orders] FOREIGN KEY([OrderId])
REFERENCES [dbo].[Orders] ([Id])
ON DELETE CASCADE
ALTER TABLE [dbo].[OrderItems] CHECK CONSTRAINT [FK_OrderItems_Orders]
ALTER TABLE [dbo].[OrderItems]  WITH CHECK ADD  CONSTRAINT [FK_OrderItems_ProductVariants] FOREIGN KEY([VariantId])
REFERENCES [dbo].[ProductVariants] ([Id])
ALTER TABLE [dbo].[OrderItems] CHECK CONSTRAINT [FK_OrderItems_ProductVariants]
GO

-- Foreign Keys for [dbo].[Payments]
ALTER TABLE [dbo].[Payments]  WITH CHECK ADD  CONSTRAINT [FK_Payments_Orders] FOREIGN KEY([OrderId])
REFERENCES [dbo].[Orders] ([Id])
ALTER TABLE [dbo].[Payments] CHECK CONSTRAINT [FK_Payments_Orders]
GO

-- Foreign Keys for [dbo].[ReturnRequests]
ALTER TABLE [dbo].[ReturnRequests]  WITH CHECK ADD  CONSTRAINT [FK_ReturnRequests_ExchangeVariant] FOREIGN KEY([ExchangeVariantId])
REFERENCES [dbo].[ProductVariants] ([Id])
ALTER TABLE [dbo].[ReturnRequests] CHECK CONSTRAINT [FK_ReturnRequests_ExchangeVariant]
ALTER TABLE [dbo].[ReturnRequests]  WITH CHECK ADD  CONSTRAINT [FK_ReturnRequests_OrderItems] FOREIGN KEY([OrderItemId])
REFERENCES [dbo].[OrderItems] ([Id])
ALTER TABLE [dbo].[ReturnRequests] CHECK CONSTRAINT [FK_ReturnRequests_OrderItems]
ALTER TABLE [dbo].[ReturnRequests]  WITH CHECK ADD  CONSTRAINT [FK_ReturnRequests_Orders] FOREIGN KEY([OrderId])
REFERENCES [dbo].[Orders] ([Id])
ALTER TABLE [dbo].[ReturnRequests] CHECK CONSTRAINT [FK_ReturnRequests_Orders]
ALTER TABLE [dbo].[ReturnRequests]  WITH CHECK ADD  CONSTRAINT [FK_ReturnRequests_ProcessedBy] FOREIGN KEY([ProcessedBy])
REFERENCES [dbo].[Users] ([Id])
ALTER TABLE [dbo].[ReturnRequests] CHECK CONSTRAINT [FK_ReturnRequests_ProcessedBy]
ALTER TABLE [dbo].[ReturnRequests]  WITH CHECK ADD  CONSTRAINT [FK_ReturnRequests_Users] FOREIGN KEY([UserId])
REFERENCES [dbo].[Users] ([Id])
ALTER TABLE [dbo].[ReturnRequests] CHECK CONSTRAINT [FK_ReturnRequests_Users]
GO

-- Foreign Keys for [dbo].[VoucherRedemptions]
ALTER TABLE [dbo].[VoucherRedemptions]  WITH CHECK ADD FOREIGN KEY([OrderId])
REFERENCES [dbo].[Orders] ([Id])
ALTER TABLE [dbo].[VoucherRedemptions]  WITH CHECK ADD FOREIGN KEY([VoucherId])
REFERENCES [dbo].[Vouchers] ([Id])
GO

-- Foreign Keys for [dbo].[ProductReviews]
ALTER TABLE [dbo].[ProductReviews]  WITH CHECK ADD  CONSTRAINT [FK_ProductReviews_Orders] FOREIGN KEY([OrderId])
REFERENCES [dbo].[Orders] ([Id])
ALTER TABLE [dbo].[ProductReviews] CHECK CONSTRAINT [FK_ProductReviews_Orders]
ALTER TABLE [dbo].[ProductReviews]  WITH CHECK ADD  CONSTRAINT [FK_ProductReviews_Products] FOREIGN KEY([ProductId])
REFERENCES [dbo].[Products] ([Id])
ON DELETE CASCADE
ALTER TABLE [dbo].[ProductReviews] CHECK CONSTRAINT [FK_ProductReviews_Products]
ALTER TABLE [dbo].[ProductReviews]  WITH CHECK ADD  CONSTRAINT [FK_ProductReviews_Users] FOREIGN KEY([UserId])
REFERENCES [dbo].[Users] ([Id])
ON DELETE SET NULL
ALTER TABLE [dbo].[ProductReviews] CHECK CONSTRAINT [FK_ProductReviews_Users]
GO

-- Foreign Keys for [dbo].[ReviewReports]
ALTER TABLE [dbo].[ReviewReports]  WITH CHECK ADD  CONSTRAINT [FK_ReviewReports_ProductReviews] FOREIGN KEY([ReviewId])
REFERENCES [dbo].[ProductReviews] ([Id])
ON DELETE CASCADE
ALTER TABLE [dbo].[ReviewReports] CHECK CONSTRAINT [FK_ReviewReports_ProductReviews]
ALTER TABLE [dbo].[ReviewReports]  WITH CHECK ADD  CONSTRAINT [FK_ReviewReports_Users] FOREIGN KEY([UserId])
REFERENCES [dbo].[Users] ([Id])
ALTER TABLE [dbo].[ReviewReports] CHECK CONSTRAINT [FK_ReviewReports_Users]
GO

-- Foreign Keys for [dbo].[CartItems]
ALTER TABLE [dbo].[CartItems]  WITH CHECK ADD FOREIGN KEY([UserId])
REFERENCES [dbo].[Users] ([Id])
ALTER TABLE [dbo].[CartItems]  WITH CHECK ADD FOREIGN KEY([VariantId])
REFERENCES [dbo].[ProductVariants] ([Id])
GO

-- Foreign Keys for [dbo].[Favorites]
ALTER TABLE [dbo].[Favorites]  WITH CHECK ADD FOREIGN KEY([ProductId])
REFERENCES [dbo].[Products] ([Id])
ALTER TABLE [dbo].[Favorites]  WITH CHECK ADD FOREIGN KEY([UserId])
REFERENCES [dbo].[Users] ([Id])
GO

-- Foreign Keys for [dbo].[Faqs]
ALTER TABLE [dbo].[Faqs]  WITH CHECK ADD  CONSTRAINT [FK_Faqs_Products] FOREIGN KEY([ProductId])
REFERENCES [dbo].[Products] ([Id])
ON DELETE CASCADE
ALTER TABLE [dbo].[Faqs] CHECK CONSTRAINT [FK_Faqs_Products]
GO

-- =====================================================================================
-- SECTION 6: VIEWS
-- =====================================================================================
-- View: v_VisibleProducts
-- ----------------------------------------------------------------------------
-- 3. Update View: dbo.v_VisibleProducts
-- ----------------------------------------------------------------------------
CREATE   VIEW dbo.v_VisibleProducts
AS
SELECT 
    p.Id,
    p.CategoryId,
    p.BrandId,
    p.Name,
    p.Slug,
    p.Description,
    p.BasePrice,
    p.DiscountPercentage,
    p.DiscountType,
    p.DiscountAmount,
    p.DiscountStartDate,
    p.DiscountEndDate,
    p.DiscountIsActive,
    p.MainImageUrl,
    p.IsActive,
    p.PublicationStatus,
    p.CreatedAt,
    p.UpdatedAt
FROM dbo.Products p
WHERE p.IsActive = 1
  AND (p.PublicationStatus IS NULL OR p.PublicationStatus = N'Published');

GO

-- View: v_VisibleProductVariants
CREATE OR ALTER VIEW dbo.v_VisibleProductVariants AS
SELECT v.* FROM dbo.ProductVariants v
JOIN dbo.ProductColors c ON c.Id = v.ProductColorId
JOIN dbo.v_VisibleProducts p ON p.Id = c.ProductId
WHERE v.IsActive = 1;

GO

-- View: v_VisibleProductColors
CREATE OR ALTER VIEW dbo.v_VisibleProductColors AS
SELECT c.* FROM dbo.ProductColors c
JOIN dbo.v_VisibleProducts p ON p.Id = c.ProductId
WHERE EXISTS (SELECT 1 FROM dbo.v_VisibleProductVariants v WHERE v.ProductColorId = c.Id);

GO

-- View: v_VisibleInventories
CREATE OR ALTER VIEW dbo.v_VisibleInventories AS
SELECT i.* FROM dbo.Inventories i
JOIN dbo.v_VisibleProductVariants v ON v.Id = i.VariantId;

GO

-- View: v_VisibleStockAuditLogs
CREATE OR ALTER VIEW dbo.v_VisibleStockAuditLogs AS
SELECT l.* FROM dbo.StockAuditLogs l
JOIN dbo.v_VisibleProductVariants v ON v.Id = l.VariantId;

GO

-- View: v_SettledOrderRevenue
CREATE OR ALTER VIEW dbo.v_SettledOrderRevenue AS
SELECT o.Id AS OrderId, o.OrderSource, paid.PaidAt,
    CONVERT(DECIMAL(18,2), CASE WHEN o.Subtotal - o.DiscountAmount > ISNULL(refunds.Amount, 0)
        THEN o.Subtotal - o.DiscountAmount - ISNULL(refunds.Amount, 0) ELSE 0 END) AS Revenue
FROM dbo.Orders o
JOIN (SELECT OrderId, MAX(PaidAt) AS PaidAt FROM dbo.Payments WHERE Status = N'Completed' GROUP BY OrderId) paid ON paid.OrderId = o.Id
OUTER APPLY (SELECT SUM(rr.RefundAmount) AS Amount FROM dbo.ReturnRequests rr
    WHERE rr.OrderId = o.Id AND rr.RequestType = N'RETURN' AND rr.ResolutionType = N'REFUND' AND rr.Status = N'Completed') refunds
WHERE o.Status IN (N'Completed', N'Delivered');

GO

-- View: v_SettledSalesLines
CREATE OR ALTER VIEW dbo.v_SettledSalesLines AS
SELECT oi.OrderId, pv.Id AS VariantId, p.Id AS ProductId, p.Name AS ProductName,
    b.Id AS BrandId, b.Name AS BrandName, c.Id AS CategoryId, c.Name AS CategoryName, settled.PaidAt,
    CASE WHEN refunds.HasReturn = 1 THEN 0 ELSE oi.Quantity END AS UnitsSold,
    CONVERT(DECIMAL(28,8), CASE WHEN allocation.Amount > ISNULL(refunds.Amount, 0)
        THEN allocation.Amount - ISNULL(refunds.Amount, 0) ELSE 0 END) AS Revenue
FROM dbo.OrderItems oi JOIN dbo.Orders o ON o.Id = oi.OrderId
JOIN dbo.v_SettledOrderRevenue settled ON settled.OrderId = o.Id
JOIN dbo.ProductVariants pv ON pv.Id = oi.VariantId
JOIN dbo.ProductColors pc ON pc.Id = pv.ProductColorId
JOIN dbo.Products p ON p.Id = pc.ProductId
JOIN dbo.Brands b ON b.Id = p.BrandId JOIN dbo.Categories c ON c.Id = p.CategoryId
CROSS APPLY (SELECT CONVERT(DECIMAL(28,8), oi.TotalPrice) * (o.Subtotal - o.DiscountAmount) / NULLIF(o.Subtotal, 0) AS Amount) allocation
OUTER APPLY (SELECT SUM(rr.RefundAmount) AS Amount, MAX(1) AS HasReturn FROM dbo.ReturnRequests rr
    WHERE rr.OrderItemId = oi.Id AND rr.RequestType = N'RETURN' AND rr.ResolutionType = N'REFUND' AND rr.Status = N'Completed') refunds;

GO

-- =====================================================================================
-- SECTION 7: TRIGGERS
-- =====================================================================================
-- Trigger: tr_Orders_ReleaseVoucher
-- Releases usage in the same transaction for every cancellation path, exactly once.
CREATE   TRIGGER dbo.tr_Orders_ReleaseVoucher ON dbo.Orders AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE r SET ReleasedAt = SYSUTCDATETIME(), UpdatedAt = SYSUTCDATETIME()
    FROM dbo.VoucherRedemptions r JOIN inserted i ON i.Id = r.OrderId
    JOIN deleted d ON d.Id = i.Id
    WHERE i.Status = N'Cancelled' AND d.Status <> N'Cancelled' AND r.ReleasedAt IS NULL;
END;

GO

-- =====================================================================================
-- SECTION 8: STORED PROCEDURES (ACTIVE ONLY)
-- =====================================================================================
-- Stored Procedure (1): sp_AddOrderItem
-- ----------------------------------------------------------------------------
-- 7. Procedure: dbo.sp_AddOrderItem (Captures Catalog Snapshots in SQL)
-- ----------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_AddOrderItem
    @OrderId INT,
    @VariantId INT,
    @Quantity INT,
    @UnitPrice DECIMAL(18,2),
    @TotalPrice DECIMAL(18,2)
AS
BEGIN
    SET NOCOUNT ON;

    IF @Quantity IS NULL OR @Quantity <= 0 OR @UnitPrice IS NULL OR @UnitPrice < 0
       OR @TotalPrice IS NULL OR @TotalPrice <> CONVERT(DECIMAL(18,2), @Quantity * @UnitPrice)
        THROW 51013, N'Order item amount is inconsistent.', 1;

    DECLARE @ProductName NVARCHAR(200),
            @SKU NVARCHAR(100),
            @ColorName NVARCHAR(100),
            @Size NVARCHAR(20);

    SELECT 
        @ProductName = p.Name,
        @SKU = v.SKU,
        @ColorName = c.Color,
        @Size = v.Size
    FROM dbo.ProductVariants v
    INNER JOIN dbo.ProductColors c ON c.Id = v.ProductColorId
    INNER JOIN dbo.Products p ON p.Id = c.ProductId
    WHERE v.Id = @VariantId;

    INSERT INTO dbo.OrderItems (OrderId, VariantId, Quantity, UnitPrice, ProductName, SKU, ColorName, Size)
    VALUES (@OrderId, @VariantId, @Quantity, @UnitPrice, @ProductName, @SKU, @ColorName, @Size);
END;

GO

-- Stored Procedure (2): sp_AddProductColor
CREATE OR ALTER PROCEDURE dbo.sp_AddProductColor
    @ProductId INT,
    @Color NVARCHAR(50),
    @ColorHex NVARCHAR(255)
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (SELECT 1 FROM dbo.ProductColors WHERE ProductId = @ProductId AND Color = @Color)
    BEGIN
        UPDATE dbo.ProductColors
        SET ColorHex = @ColorHex
        WHERE ProductId = @ProductId AND Color = @Color;
    END
    ELSE
    BEGIN
        INSERT INTO dbo.ProductColors (ProductId, Color, ColorHex)
        VALUES (@ProductId, @Color, @ColorHex);
    END

    SELECT Id, ProductId, Color, ColorHex, CreatedAt
    FROM dbo.ProductColors
    WHERE ProductId = @ProductId AND Color = @Color;
END;

GO

-- Stored Procedure (3): sp_AddProductReview
CREATE OR ALTER PROCEDURE dbo.sp_AddProductReview
    @ProductId INT,
    @UserId INT = NULL,
    @OrderId INT = NULL,
    @ReviewerName NVARCHAR(100),
    @Rating INT,
    @Title NVARCHAR(150) = NULL,
    @Comment NVARCHAR(MAX),
    @IsVerifiedPurchase BIT = 0,
    @NewReviewId INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @Verified BIT = 0;
        IF @UserId IS NOT NULL AND @OrderId IS NOT NULL AND EXISTS
        (
            SELECT 1
            FROM dbo.Orders o
            JOIN dbo.OrderItems oi ON oi.OrderId = o.Id
            JOIN dbo.ProductVariants pv ON pv.Id = oi.VariantId
            JOIN dbo.ProductColors pc ON pc.Id = pv.ProductColorId
            WHERE o.Id = @OrderId AND o.UserId = @UserId
              AND o.Status = N'Completed' AND pc.ProductId = @ProductId
        )
            SET @Verified = 1;

        IF (@OrderId IS NOT NULL OR @IsVerifiedPurchase = 1) AND @Verified = 0
            THROW 51014, N'Linked completed purchase not found.', 1;

        INSERT INTO dbo.ProductReviews (
            ProductId, UserId, OrderId, ReviewerName, Rating, Title, Comment, IsVerifiedPurchase, IsHidden
        )
        VALUES (
            @ProductId, @UserId, @OrderId, @ReviewerName, @Rating, @Title, @Comment, @Verified, 0
        );

        SET @NewReviewId = SCOPE_IDENTITY();

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;

GO

-- Stored Procedure (4): sp_AdminAddProductGalleryImage
-- 2. Add Stored Procedure for Product Gallery Image
CREATE OR ALTER PROCEDURE dbo.sp_AdminAddProductGalleryImage
    @ProductId INT,
    @ImageUrl NVARCHAR(500),
    @AltText NVARCHAR(200) = NULL,
    @DisplayOrder INT = 1
AS
BEGIN
    SET NOCOUNT ON;
    
    IF NOT EXISTS (SELECT 1 FROM dbo.Products WHERE Id = @ProductId)
        THROW 52107, N'Invalid product ID for gallery.', 1;

    INSERT INTO dbo.ProductGalleryImages (ProductId, ImageUrl, AltText, DisplayOrder)
    VALUES (@ProductId, @ImageUrl, @AltText, @DisplayOrder);

    SELECT SCOPE_IDENTITY() AS GalleryImageId;
END;

GO

-- Stored Procedure (5): sp_AdminAdjustStock
CREATE OR ALTER PROCEDURE dbo.sp_AdminAdjustStock
    @VariantId INT,
    @QuantityChanged INT,
    @UserId INT = NULL,
    @ReferenceNumber NVARCHAR(100),
    @Notes NVARCHAR(500),
    @NewStock INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @QuantityChanged <= 0
        THROW 52004, N'Stock In quantity must be a positive integer greater than zero.', 1;
    IF NULLIF(LTRIM(RTRIM(@Notes)), N'') IS NULL
        THROW 52005, N'A reference note or reason is required for stock addition.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @OldStock INT, @Reserved INT, @Reorder INT, @InventoryId INT;
        SELECT
            @OldStock = CurrentStock,
            @Reserved = ReservedStock,
            @Reorder = ReorderPoint,
            @InventoryId = Id
        FROM dbo.Inventories WITH (UPDLOCK, ROWLOCK)
        WHERE VariantId = @VariantId;

        IF @OldStock IS NULL
            THROW 52006, N'Inventory record not found for variant.', 1;

        SET @NewStock = @OldStock + @QuantityChanged;

        UPDATE dbo.Inventories
        SET CurrentStock = @NewStock,
            LastRestockedAt = SYSUTCDATETIME(),
            UpdatedAt = SYSUTCDATETIME()
        WHERE Id = @InventoryId;

        INSERT dbo.StockAuditLogs
            (VariantId, UserId, ChangeType, PreviousStock, QuantityChanged, ReferenceNumber, Notes)
        VALUES
            (@VariantId, @UserId, N'RESTOCK', @OldStock, @QuantityChanged, @ReferenceNumber, @Notes);

        IF @NewStock - @Reserved > @Reorder
        BEGIN
            UPDATE dbo.RestockAlerts
            SET IsDismissed = 1, DismissedAt = SYSUTCDATETIME()
            WHERE InventoryId = @InventoryId AND IsDismissed = 0;
        END;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;

GO

-- Stored Procedure (6): sp_AdminBrandInventoryDetails
CREATE OR ALTER PROCEDURE dbo.sp_AdminBrandInventoryDetails
AS
BEGIN
    SET NOCOUNT ON;
    SELECT b.Name AS Brand, p.Id AS ProductId, v.Id AS VariantId,
           p.Name AS ProductName, cat.Name AS CategoryName, p.MainImageUrl,
           c.Color, v.Size, v.SKU, i.CurrentStock AS OnHandStock,
           i.CurrentStock - i.ReservedStock AS AvailableStock,
           i.ReorderPoint,
           CASE WHEN i.CurrentStock - i.ReservedStock <= 0 THEN N'out_of_stock'
                WHEN i.CurrentStock - i.ReservedStock <= i.ReorderPoint THEN N'low_stock'
                ELSE N'in_stock' END AS StockStatus
    FROM dbo.v_VisibleInventories i
    JOIN dbo.v_VisibleProductVariants v ON v.Id = i.VariantId
    JOIN dbo.v_VisibleProductColors c ON c.Id = v.ProductColorId
    JOIN dbo.v_VisibleProducts p ON p.Id = c.ProductId
    JOIN dbo.Brands b ON b.Id = p.BrandId
    JOIN dbo.Categories cat ON cat.Id = p.CategoryId
    ORDER BY b.Name, p.Name, c.Color, v.Size;
END;

GO

-- Stored Procedure (7): sp_AdminBrands
CREATE OR ALTER PROCEDURE dbo.sp_AdminBrands
AS
BEGIN
    SET NOCOUNT ON;
    SELECT Id, Name, LogoUrl, Website, IsActive FROM dbo.Brands ORDER BY Name;
END;

GO

-- Stored Procedure (8): sp_AdminCatalogProducts
CREATE OR ALTER PROCEDURE dbo.sp_AdminCatalogProducts
    @Search NVARCHAR(200) = NULL,
    @Brand NVARCHAR(100) = NULL,
    @Category NVARCHAR(100) = NULL,
    @ProductId INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @Search = NULLIF(LTRIM(RTRIM(@Search)), N'');
    SET @Brand = NULLIF(LTRIM(RTRIM(@Brand)), N'');
    SET @Category = NULLIF(LTRIM(RTRIM(@Category)), N'');
    IF @Brand = N'all' SET @Brand = NULL;
    IF @Category = N'all' SET @Category = NULL;
    DECLARE @Now DATETIME2 = SYSUTCDATETIME();

    SELECT 
        p.Id, 
        p.Name, 
        p.Slug, 
        p.Description, 
        p.CategoryId, 
        c.Name AS Category,
        p.BrandId, 
        b.Name AS Brand, 
        p.BasePrice, 
        p.DiscountPercentage,
        p.DiscountType,
        p.DiscountAmount,
        p.DiscountStartDate,
        p.DiscountEndDate,
        p.DiscountIsActive,
        CONVERT(BIT, CASE
            WHEN ISNULL(p.DiscountIsActive, 1) = 1
                 AND (p.DiscountStartDate IS NULL OR p.DiscountStartDate <= @Now)
                 AND (p.DiscountEndDate IS NULL OR p.DiscountEndDate >= @Now)
                 AND (p.DiscountPercentage > 0 OR (UPPER(LTRIM(RTRIM(ISNULL(p.DiscountType, '')))) IN (N'FIXED_AMOUNT', N'FIXEDAMOUNT') AND p.DiscountAmount > 0))
            THEN 1 ELSE 0
        END) AS HasActiveDiscount,
        dbo.fn_CalculateEffectivePrice(p.BasePrice, 0, p.DiscountPercentage, p.DiscountType, p.DiscountAmount, p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive) AS EffectivePrice,
        p.MainImageUrl, 
        p.IsActive, 
        p.PublicationStatus,
        p.CreatedAt,
        p.UpdatedAt,
        (
            SELECT COUNT(*) 
            FROM dbo.ProductVariants v 
            JOIN dbo.ProductColors pc ON pc.Id = v.ProductColorId 
            WHERE pc.ProductId = p.Id AND v.IsActive = 1
        ) AS VariantCount
    FROM dbo.Products p 
    JOIN dbo.Categories c ON c.Id = p.CategoryId 
    JOIN dbo.Brands b ON b.Id = p.BrandId
    WHERE (@ProductId IS NULL OR p.Id = @ProductId)
      AND (@Brand IS NULL OR b.Name = @Brand)
      AND (@Category IS NULL OR c.Name = @Category OR c.Slug = @Category)
      AND (@Search IS NULL 
           OR p.Name LIKE N'%' + @Search + N'%' 
           OR p.Slug LIKE N'%' + @Search + N'%'
           OR b.Name LIKE N'%' + @Search + N'%'
           OR c.Name LIKE N'%' + @Search + N'%'
           OR CONCAT(b.Name, N' ', p.Name) LIKE N'%' + @Search + N'%'
           OR EXISTS (
               SELECT 1 
               FROM dbo.ProductVariants v 
               JOIN dbo.ProductColors pc ON pc.Id = v.ProductColorId 
               WHERE pc.ProductId = p.Id AND v.SKU LIKE N'%' + @Search + N'%'
           )
      )
    ORDER BY ISNULL(p.UpdatedAt, p.CreatedAt) DESC, p.Id DESC;
END;

GO

-- Stored Procedure (9): sp_AdminCategories
CREATE OR ALTER PROCEDURE dbo.sp_AdminCategories
AS
BEGIN
    SET NOCOUNT ON;
    SELECT Id, Name, Slug, Description, DisplayOrder, IsActive FROM dbo.Categories ORDER BY DisplayOrder, Name;
END;

GO

-- Stored Procedure (10): sp_AdminClearProductGallery
-- 4. Clear Product Gallery Images
CREATE OR ALTER PROCEDURE dbo.sp_AdminClearProductGallery
    @ProductId INT
AS
BEGIN
    SET NOCOUNT ON;
    DELETE FROM dbo.ProductGalleryImages WHERE ProductId = @ProductId;
END;

GO

-- Stored Procedure (11): sp_AdminColors
-- 2. Retrieve product colors for admin API
CREATE OR ALTER PROCEDURE dbo.sp_AdminColors
    @ProductId INT
AS
BEGIN
    SET NOCOUNT ON;
    SELECT c.Id, c.ProductId, c.Color, c.ColorHex, c.ColorType, c.GradientAngle,
           (SELECT ColorHex FROM dbo.ProductColorStops WHERE ProductColorId = c.Id AND StopOrder = 1) AS Stop1,
           (SELECT ColorHex FROM dbo.ProductColorStops WHERE ProductColorId = c.Id AND StopOrder = 2) AS Stop2,
           (SELECT ColorHex FROM dbo.ProductColorStops WHERE ProductColorId = c.Id AND StopOrder = 3) AS Stop3,
           (SELECT ColorHex FROM dbo.ProductColorStops WHERE ProductColorId = c.Id AND StopOrder = 4) AS Stop4
    FROM dbo.ProductColors c
    WHERE c.ProductId = @ProductId
    ORDER BY c.Color;
END;

GO

-- Stored Procedure (12): sp_AdminCreateProductWithVariants
-- ----------------------------------------------------------------------------
-- 14. Update Procedure: dbo.sp_AdminCreateProductWithVariants
-- ----------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_AdminCreateProductWithVariants
    @CategoryId INT,
    @BrandId INT,
    @Name NVARCHAR(200),
    @Slug NVARCHAR(220),
    @Description NVARCHAR(MAX),
    @RidingStyle NVARCHAR(50) = NULL, -- Deprecated, kept optional
    @BasePrice DECIMAL(18,2),
    @DiscountPercentage INT = 0,
    @DiscountType NVARCHAR(20) = N'PERCENTAGE',
    @DiscountAmount DECIMAL(18,2) = 0.00,
    @DiscountStartDate DATETIME2 = NULL,
    @DiscountEndDate DATETIME2 = NULL,
    @MainImageUrl NVARCHAR(500),
    @VariantsJson NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF NULLIF(LTRIM(RTRIM(@Name)), N'') IS NULL OR NULLIF(LTRIM(RTRIM(@Slug)), N'') IS NULL
       OR @BasePrice < 0
        THROW 52301, N'Invalid product basic details.', 1;

    BEGIN TRANSACTION;

    INSERT INTO dbo.Products (
        CategoryId, BrandId, Name, Slug, Description, BasePrice,
        DiscountPercentage, DiscountType, DiscountAmount, DiscountStartDate, DiscountEndDate, DiscountIsActive,
        MainImageUrl, IsActive, PublicationStatus, CreatedAt, UpdatedAt
    )
    VALUES (
        @CategoryId, @BrandId, @Name, @Slug, @Description, @BasePrice,
        ISNULL(@DiscountPercentage, 0), ISNULL(@DiscountType, N'PERCENTAGE'), ISNULL(@DiscountAmount, 0.00),
        @DiscountStartDate, @DiscountEndDate, 1,
        @MainImageUrl, 1, N'Published', SYSUTCDATETIME(), SYSUTCDATETIME()
    );

    DECLARE @ProductId INT = SCOPE_IDENTITY();

    -- Parse and insert variants JSON if provided
    DECLARE @ParsedVariants TABLE (
        Color NVARCHAR(100),
        ColorHex NVARCHAR(20),
        Size NVARCHAR(20),
        SKU NVARCHAR(100),
        PriceAdjustment DECIMAL(18,2),
        Stock INT,
        ReorderPoint INT
    );

    IF @VariantsJson IS NOT NULL AND ISJSON(@VariantsJson) = 1
    BEGIN
        INSERT INTO @ParsedVariants (Color, ColorHex, Size, SKU, PriceAdjustment, Stock, ReorderPoint)
        SELECT 
            Color,
            ColorHex,
            Size,
            SKU,
            ISNULL(PriceAdjustment, 0.00),
            ISNULL(Stock, 0),
            ISNULL(ReorderPoint, 5)
        FROM OPENJSON(@VariantsJson)
        WITH (
            Color NVARCHAR(100) '$.Color',
            ColorHex NVARCHAR(20) '$.ColorHex',
            Size NVARCHAR(20) '$.Size',
            SKU NVARCHAR(100) '$.SKU',
            PriceAdjustment DECIMAL(18,2) '$.PriceAdjustment',
            Stock INT '$.Stock',
            ReorderPoint INT '$.ReorderPoint'
        );
    END;

    -- Color deduplication mapping
    DECLARE @ColorMap TABLE (Color NVARCHAR(100), ColorHex NVARCHAR(20), ColorId INT);

    INSERT INTO dbo.ProductColors (ProductId, Color, ColorHex)
    OUTPUT inserted.Color, inserted.ColorHex, inserted.Id INTO @ColorMap (Color, ColorHex, ColorId)
    SELECT DISTINCT @ProductId, Color, ColorHex
    FROM @ParsedVariants;

    -- Insert variants and stock
    DECLARE @VariantId INT, @Size NVARCHAR(20), @SKU NVARCHAR(100), @Adj DECIMAL(18,2), @Stock INT, @Reorder INT, @MappedColorId INT;

    DECLARE cur_vars CURSOR LOCAL FAST_FORWARD FOR 
        SELECT m.ColorId, v.Size, v.SKU, v.PriceAdjustment, v.Stock, v.ReorderPoint
        FROM @ParsedVariants v
        JOIN @ColorMap m ON m.Color = v.Color;

    OPEN cur_vars;
    FETCH NEXT FROM cur_vars INTO @MappedColorId, @Size, @SKU, @Adj, @Stock, @Reorder;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        INSERT INTO dbo.ProductVariants (ProductColorId, SKU, Size, PriceAdjustment, IsActive)
        VALUES (@MappedColorId, @SKU, @Size, @Adj, 1);
        SET @VariantId = SCOPE_IDENTITY();

        INSERT INTO dbo.Inventories (VariantId, CurrentStock, ReservedStock, ReorderPoint, LastRestockedAt)
        VALUES (@VariantId, @Stock, 0, @Reorder, SYSUTCDATETIME());

        IF @Stock > 0
        BEGIN
            INSERT INTO dbo.StockAuditLogs (VariantId, UserId, ChangeType, PreviousStock, QuantityChanged, ReferenceNumber, Notes)
            VALUES (@VariantId, 1, 'STOCK_IN', 0, @Stock, 'INIT-CATALOG', 'Initial stock on product creation');
        END;

        FETCH NEXT FROM cur_vars INTO @MappedColorId, @Size, @SKU, @Adj, @Stock, @Reorder;
    END;

    CLOSE cur_vars;
    DEALLOCATE cur_vars;

    COMMIT TRANSACTION;

    SELECT @ProductId AS Id;
END;

GO

-- Stored Procedure (13): sp_AdminDailySettledOrders
-- 2. STORED PROCEDURE: sp_AdminDailySettledOrders
-- Updated: ItemCount uses SUM(oi.Quantity)
-- =====================================================================================
CREATE OR ALTER PROCEDURE dbo.sp_AdminDailySettledOrders
    @TargetDate DATE
AS
BEGIN
    SET NOCOUNT ON;

    ;WITH OrderSales AS (
        SELECT 
            o.Id,
            o.OrderNumber,
            o.CustomerName,
            o.CustomerEmail,
            o.CustomerPhone,
            o.OrderSource,
            o.Status,
            (o.Subtotal - o.DiscountAmount) - ISNULL(
                (SELECT SUM(ISNULL(rr.RefundAmount, 0.00))
                 FROM dbo.ReturnRequests rr
                 JOIN dbo.OrderItems oi ON rr.OrderItemId = oi.Id
                 WHERE rr.OrderId = o.Id AND rr.RequestType = N'RETURN' AND rr.ResolutionType = N'REFUND' AND rr.Status = N'Completed'), 0.00
            ) AS NetMerchandiseRevenue,
            o.CreatedAt,
            o.ShippingMethod,
            o.ShippingFee,
            o.ShippingRegion,
            o.ShippingAddress,
            o.ShippingBarangay,
            o.ShippingCity,
            o.ShippingProvince,
            o.ShippingPostalCode,
            o.Courier,
            o.TrackingNumber,
            o.DeliveryNotes,
            ISNULL((SELECT SUM(oi.Quantity) FROM dbo.OrderItems oi WHERE oi.OrderId = o.Id), 0) AS ItemCount,
            p.Status AS PaymentStatus,
            p.PaymentGateway AS PaymentMethod,
            p.PaidAt
        FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY OrderId ORDER BY PaidAt DESC, Id DESC) AS PaymentRank
            FROM dbo.Payments WHERE Status = N'Completed') p
        JOIN dbo.Orders o ON o.Id = p.OrderId
        WHERE p.PaymentRank = 1
          AND o.Status IN (N'Completed', N'Delivered')
          AND CONVERT(DATE, p.PaidAt) = @TargetDate
    )
    SELECT 
        Id,
        OrderNumber,
        CustomerName,
        CustomerEmail,
        CustomerPhone,
        OrderSource,
        Status,
        NetMerchandiseRevenue AS TotalAmount,
        CreatedAt,
        ShippingMethod,
        ShippingFee,
        ShippingRegion,
        ShippingAddress,
        ShippingBarangay,
        ShippingCity,
        ShippingProvince,
        ShippingPostalCode,
        Courier,
        TrackingNumber,
        DeliveryNotes,
        ItemCount,
        PaymentStatus,
        PaymentMethod
    FROM OrderSales
    ORDER BY PaidAt DESC, Id DESC;
END;

GO

-- Stored Procedure (14): sp_AdminDashboard
CREATE OR ALTER PROCEDURE dbo.sp_AdminDashboard
    @IncludeRevenue BIT = 0
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @TodayStart DATETIME2 = CONVERT(DATETIME2, CONVERT(DATE, SYSUTCDATETIME()));
    DECLARE @TomorrowStart DATETIME2 = DATEADD(DAY, 1, @TodayStart);
    DECLARE @YesterdayStart DATETIME2 = DATEADD(DAY, -1, @TodayStart);

    ;WITH StockAtTodayStart AS
    (
        SELECT
            i.Id,
            i.ReservedStock,
            i.ReorderPoint,
            CASE
                WHEN v.CreatedAt >= @TodayStart THEN 0
                ELSE i.CurrentStock - ISNULL(SUM(CASE WHEN l.CreatedAt >= @TodayStart THEN l.QuantityChanged ELSE 0 END), 0)
            END AS PreviousStock
        FROM dbo.v_VisibleInventories i
        JOIN dbo.v_VisibleProductVariants v ON v.Id = i.VariantId
        LEFT JOIN dbo.v_VisibleStockAuditLogs l ON l.VariantId = i.VariantId
        GROUP BY i.Id, i.CurrentStock, i.ReservedStock, i.ReorderPoint, v.CreatedAt
    ),
    OrderSales AS (
        SELECT 
            p.PaidAt,
            -- Merchandise sales exclude shipping and completed manual refunds.
            (o.Subtotal - o.DiscountAmount) - ISNULL(
                (SELECT SUM(ISNULL(rr.RefundAmount, 0.00))
                 FROM dbo.ReturnRequests rr
                 JOIN dbo.OrderItems oi ON rr.OrderItemId = oi.Id
                 WHERE rr.OrderId = o.Id AND rr.RequestType = N'RETURN' AND rr.ResolutionType = N'REFUND' AND rr.Status = N'Completed'), 0.00
            ) AS NetRevenue
        FROM (SELECT OrderId, MAX(PaidAt) AS PaidAt FROM dbo.Payments WHERE Status = N'Completed' GROUP BY OrderId) p
        JOIN dbo.Orders o ON o.Id = p.OrderId
        WHERE 1 = 1
          AND o.Status IN (N'Completed', N'Delivered')
    )
    SELECT
        (SELECT ISNULL(SUM(CurrentStock), 0) FROM dbo.v_VisibleInventories) AS OnHandStock,
        (SELECT ISNULL(SUM(CurrentStock - ReservedStock), 0) FROM dbo.v_VisibleInventories) AS AvailableStock,
        (SELECT COUNT(*) FROM dbo.v_VisibleInventories WHERE IsLowStock = 1) AS LowStockCount,
        (SELECT COUNT(*) FROM dbo.v_VisibleInventories WHERE CurrentStock - ReservedStock = 0) AS OutOfStockCount,
        (SELECT COUNT(*) FROM dbo.Orders WHERE Status IN (N'PendingPayment', N'Processing', N'ReadyForPickup')) AS ActiveOrders,
        (SELECT ISNULL(SUM(PreviousStock), 0) FROM StockAtTodayStart) AS YesterdayOnHandStock,
        (SELECT ISNULL(SUM(CASE WHEN PreviousStock > ReservedStock THEN PreviousStock - ReservedStock ELSE 0 END), 0)
         FROM StockAtTodayStart) AS YesterdayAvailableStock,
        (SELECT COUNT(*) FROM StockAtTodayStart WHERE PreviousStock > 0 AND PreviousStock - ReservedStock <= ReorderPoint) AS YesterdayLowStockCount,
        (SELECT COUNT(*) FROM dbo.Orders WHERE CreatedAt >= @YesterdayStart AND CreatedAt < @TodayStart) AS YesterdayOrdersCount,
        CASE WHEN @IncludeRevenue = 1 THEN
            ISNULL((SELECT SUM(CASE WHEN NetRevenue > 0 THEN NetRevenue ELSE 0.00 END) 
                    FROM OrderSales 
                    WHERE PaidAt >= @TodayStart AND PaidAt < @TomorrowStart), 0.00)
        ELSE NULL END AS TodayRevenue,
        CASE WHEN @IncludeRevenue = 1 THEN
            ISNULL((SELECT SUM(CASE WHEN NetRevenue > 0 THEN NetRevenue ELSE 0.00 END) 
                    FROM OrderSales 
                    WHERE PaidAt >= @YesterdayStart AND PaidAt < @TodayStart), 0.00)
        ELSE NULL END AS YesterdayRevenue;
END;

GO

-- Stored Procedure (15): sp_AdminDeleteProduct
-- ----------------------------------------------------------------------------
-- 12. Update Procedure: dbo.sp_AdminDeleteProduct
-- ----------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_AdminDeleteProduct
    @ProductId INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Products WHERE Id = @ProductId)
    BEGIN
        THROW 52020, N'Product not found.', 1;
    END

    BEGIN TRANSACTION;

    DECLARE @ProductName NVARCHAR(200);
    SELECT @ProductName = Name FROM dbo.Products WHERE Id = @ProductId;

    -- Check if product variants have historical customer orders
    DECLARE @HasOrders BIT = 0;
    IF EXISTS (
        SELECT 1 
        FROM dbo.OrderItems oi
        JOIN dbo.ProductVariants pv ON pv.Id = oi.VariantId
        JOIN dbo.ProductColors pc ON pc.Id = pv.ProductColorId
        WHERE pc.ProductId = @ProductId
    )
    BEGIN
        SET @HasOrders = 1;
    END

    IF @HasOrders = 1
    BEGIN
        -- Soft delete: Deactivate the product and its variants to preserve financial order history
        UPDATE dbo.Products 
        SET IsActive = 0, 
            PublicationStatus = N'Archived',
            UpdatedAt = SYSUTCDATETIME() 
        WHERE Id = @ProductId;

        UPDATE pv
        SET pv.IsActive = 0
        FROM dbo.ProductVariants pv
        JOIN dbo.ProductColors pc ON pc.Id = pv.ProductColorId
        WHERE pc.ProductId = @ProductId;

        COMMIT TRANSACTION;

        SELECT 
            @ProductId AS ProductId,
            @ProductName AS ProductName,
            N'SoftDeleted' AS Status,
            N'Product has historical order transactions. It has been deactivated and archived.' AS Message;
    END
    ELSE
    BEGIN
        -- Hard delete: No order history exists, safely remove child records in dependency order
        DELETE FROM dbo.StockAuditLogs 
        WHERE VariantId IN (
            SELECT pv.Id 
            FROM dbo.ProductVariants pv
            JOIN dbo.ProductColors pc ON pc.Id = pv.ProductColorId
            WHERE pc.ProductId = @ProductId
        );

        DELETE FROM dbo.Inventories 
        WHERE VariantId IN (
            SELECT pv.Id 
            FROM dbo.ProductVariants pv
            JOIN dbo.ProductColors pc ON pc.Id = pv.ProductColorId
            WHERE pc.ProductId = @ProductId
        );

        DELETE FROM dbo.ProductGalleryImages 
        WHERE ProductId = @ProductId;

        DELETE FROM dbo.ProductSpecificationValues 
        WHERE ProductId = @ProductId;

        DELETE pv
        FROM dbo.ProductVariants pv
        JOIN dbo.ProductColors pc ON pc.Id = pv.ProductColorId
        WHERE pc.ProductId = @ProductId;

        DELETE FROM dbo.ProductColorStops
        WHERE ProductColorId IN (SELECT Id FROM dbo.ProductColors WHERE ProductId = @ProductId);

        DELETE FROM dbo.ProductColors 
        WHERE ProductId = @ProductId;

        DELETE FROM dbo.Products 
        WHERE Id = @ProductId;

        COMMIT TRANSACTION;

        SELECT 
            @ProductId AS ProductId,
            @ProductName AS ProductName,
            N'Deleted' AS Status,
            N'Product and its configuration were successfully deleted.' AS Message;
    END
END;

GO

-- Stored Procedure (16): sp_AdminGallery
CREATE OR ALTER PROCEDURE dbo.sp_AdminGallery @ProductId INT
AS
BEGIN
    SET NOCOUNT ON;
    SELECT Id, ProductId, ImageUrl, AltText, DisplayOrder, IsActive
    FROM dbo.ProductGalleryImages WHERE ProductId = @ProductId ORDER BY DisplayOrder;
END;

GO

-- Stored Procedure (17): sp_AdminGetProductComplete
CREATE OR ALTER PROCEDURE dbo.sp_AdminGetProductComplete
    @ProductId INT
AS
BEGIN
    SET NOCOUNT ON;

    -- Result 1: Product Header Info
    SELECT p.Id, p.CategoryId, p.BrandId, p.Name, p.Slug, p.Description,
           p.BasePrice, p.DiscountPercentage, p.DiscountType, p.DiscountAmount,
           p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive,
           p.MainImageUrl, p.IsActive, p.PublicationStatus,
           b.Name AS BrandName, c.Name AS CategoryName
    FROM dbo.Products p
    INNER JOIN dbo.Brands b ON b.Id = p.BrandId
    INNER JOIN dbo.Categories c ON c.Id = p.CategoryId
    WHERE p.Id = @ProductId;

    -- Result 2: Product Specifications
    SELECT d.SpecificationKey, d.DisplayName, v.SpecificationValue,
           ISNULL(cs.DisplayOrder, 99) AS DisplayOrder
    FROM dbo.ProductSpecificationValues v
    INNER JOIN dbo.SpecificationDefinitions d ON d.Id = v.SpecificationId
    LEFT JOIN dbo.CategorySpecifications cs ON cs.SpecificationId = d.Id AND cs.CategoryId = (SELECT CategoryId FROM dbo.Products WHERE Id = @ProductId)
    WHERE v.ProductId = @ProductId
    ORDER BY ISNULL(cs.DisplayOrder, 99) ASC, d.DisplayName ASC;

    -- Result 3: Product Colors
    SELECT Id, Color, ColorHex, ColorType, GradientAngle
    FROM dbo.ProductColors
    WHERE ProductId = @ProductId
    ORDER BY Id ASC;

    -- Result 4: Product Variants
    SELECT pv.Id, pv.Id AS VariantId, pv.ProductColorId, pc.Color, pc.ColorHex, pv.SKU, pv.Size, pv.PriceAdjustment,
           ISNULL(i.CurrentStock, 0) AS CurrentStock,
           ISNULL(i.ReorderPoint, 5) AS ReorderPoint,
           pv.IsActive
    FROM dbo.ProductVariants pv
    JOIN dbo.ProductColors pc ON pc.Id = pv.ProductColorId
    LEFT JOIN dbo.Inventories i ON i.VariantId = pv.Id
    WHERE pc.ProductId = @ProductId
    ORDER BY pv.Id ASC;

    -- Result 5: Gallery Images
    SELECT Id, ImageUrl, AltText, DisplayOrder, IsActive
    FROM dbo.ProductGalleryImages
    WHERE ProductId = @ProductId
    ORDER BY DisplayOrder ASC, Id ASC;
END;

GO

-- Stored Procedure (18): sp_AdminGetReturnRequests
CREATE OR ALTER PROCEDURE dbo.sp_AdminGetReturnRequests
    @Status NVARCHAR(30) = N'ALL',
    @Search NVARCHAR(100) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    SELECT 
        rma.Id,
        rma.RmaNumber,
        rma.OrderId,
        o.OrderNumber,
        o.CustomerEmail,
        o.CustomerPhone,
        ISNULL(NULLIF(LTRIM(RTRIM(CONCAT(u.FirstName, N' ', u.LastName))), N''), ISNULL(o.CustomerName, N'Store Customer')) AS CustomerName,
        rma.OrderItemId,
        oi.VariantId,
        p.Name AS ProductName,
        pc.Color AS ColorName,
        pv.Size,
        oi.Quantity,
        oi.UnitPrice,
        rma.RequestType,
        rma.Reason,
        rma.ExchangeVariantId,
        rma.CustomerNotes,
        rma.Status,
        rma.ResolutionType,
        rma.RefundAmount,
        rma.Restocked,
        rma.AdminNotes,
        rma.ProcessedBy,
        LTRIM(RTRIM(CONCAT(pb.FirstName, N' ', pb.LastName))) AS ProcessedByName,
        rma.CreatedAt,
        rma.UpdatedAt
    FROM dbo.ReturnRequests rma
    INNER JOIN dbo.Orders o ON o.Id = rma.OrderId
    INNER JOIN dbo.OrderItems oi ON oi.Id = rma.OrderItemId
    INNER JOIN dbo.ProductVariants pv ON pv.Id = oi.VariantId
    INNER JOIN dbo.ProductColors pc ON pc.Id = pv.ProductColorId
    INNER JOIN dbo.Products p ON p.Id = pc.ProductId
    LEFT JOIN dbo.Users u ON u.Id = rma.UserId
    LEFT JOIN dbo.Users pb ON pb.Id = rma.ProcessedBy
    WHERE (@Status = N'ALL' OR rma.Status = @Status)
      AND (@Search IS NULL OR @Search = N'' OR 
           rma.RmaNumber LIKE N'%' + @Search + N'%' OR 
           o.OrderNumber LIKE N'%' + @Search + N'%' OR 
           o.CustomerEmail LIKE N'%' + @Search + N'%' OR 
           p.Name LIKE N'%' + @Search + N'%')
    ORDER BY 
        CASE WHEN rma.Status = N'Pending' THEN 0 ELSE 1 END,
        rma.CreatedAt DESC;
END;

GO

-- Stored Procedure (19): sp_AdminGetReviews
CREATE OR ALTER PROCEDURE dbo.sp_AdminGetReviews
    @Filter NVARCHAR(20) = N'ALL', -- 'ALL', 'PUBLISHED', 'HIDDEN', 'REPORTED'
    @Search NVARCHAR(100) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    SELECT 
        r.Id,
        r.ProductId,
        p.Name AS ProductName,
        b.Name AS BrandName,
        r.UserId,
        r.OrderId,
        r.ReviewerName,
        r.Rating,
        r.Title,
        r.Comment,
        r.IsVerifiedPurchase,
        r.IsHidden,
        (SELECT COUNT(*) FROM dbo.ReviewReports rep WHERE rep.ReviewId = r.Id) AS FlagCount,
        r.CreatedAt
    FROM dbo.ProductReviews r
    INNER JOIN dbo.Products p ON p.Id = r.ProductId
    INNER JOIN dbo.Brands b ON b.Id = p.BrandId
    WHERE (@Filter = N'ALL' OR
           (@Filter = N'PUBLISHED' AND r.IsHidden = 0) OR
           (@Filter = N'HIDDEN' AND r.IsHidden = 1) OR
           (@Filter = N'REPORTED' AND EXISTS (SELECT 1 FROM dbo.ReviewReports rep WHERE rep.ReviewId = r.Id)))
      AND (@Search IS NULL OR @Search = N'' OR 
           r.ReviewerName LIKE N'%' + @Search + N'%' OR 
           r.Title LIKE N'%' + @Search + N'%' OR 
           r.Comment LIKE N'%' + @Search + N'%' OR 
           p.Name LIKE N'%' + @Search + N'%')
    ORDER BY 
        CASE WHEN @Filter = N'REPORTED' THEN (SELECT COUNT(*) FROM dbo.ReviewReports rep WHERE rep.ReviewId = r.Id) ELSE 0 END DESC,
        r.CreatedAt DESC;
END;

GO

-- Stored Procedure (20): sp_AdminGlobalSearch
CREATE OR ALTER PROCEDURE dbo.sp_AdminGlobalSearch
    @Query NVARCHAR(100),
    @Limit INT = 8
AS
BEGIN
    SET NOCOUNT ON;
    SET @Query = LTRIM(RTRIM(@Query));
    IF @Query IS NULL OR LEN(@Query) < 1
    BEGIN
        SELECT TOP 0 '' AS Category, '' AS Title, '' AS Subtitle, '' AS Url, '' AS Badge;
        RETURN;
    END;

    -- 1. Point of Sale (Direct POS Action for sellable in-stock items)
    SELECT TOP (@Limit)
        'Point of Sale' AS Category,
        CONCAT(b.Name, ' ', p.Name, ' (', c.Color, ' - ', v.Size, ')') AS Title,
        CONCAT(NCHAR(8369), FORMAT(dbo.fn_CalculateEffectivePrice(p.BasePrice, v.PriceAdjustment, p.DiscountPercentage, p.DiscountType, p.DiscountAmount, p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive), 'N2'), NCHAR(32), NCHAR(8226), NCHAR(32), ISNULL(i.CurrentStock, 0), ' in stock', NCHAR(32), NCHAR(8226), NCHAR(32), 'SKU: ', v.SKU) AS Subtitle,
        CONCAT('/Pages/Admin/POS/POS.aspx?search=', v.SKU) AS Url,
        'Sell in POS' AS Badge
    FROM dbo.v_VisibleProductVariants v
    JOIN dbo.v_VisibleProductColors c ON c.Id = v.ProductColorId
    JOIN dbo.v_VisibleProducts p ON p.Id = c.ProductId
    JOIN dbo.Brands b ON b.Id = p.BrandId
    LEFT JOIN dbo.v_VisibleInventories i ON i.VariantId = v.Id
    WHERE v.IsActive = 1 AND p.IsActive = 1 AND ISNULL(i.CurrentStock, 0) > 0
      AND (
          p.Name LIKE '%' + @Query + '%'
          OR b.Name LIKE '%' + @Query + '%'
          OR CONCAT(b.Name, ' ', p.Name) LIKE '%' + @Query + '%'
          OR CONCAT(b.Name, ' ', p.Name, ' ', c.Color) LIKE '%' + @Query + '%'
          OR v.SKU LIKE '%' + @Query + '%'
          OR c.Color LIKE '%' + @Query + '%'
      )

    UNION ALL

    -- 2a. Brands Matching Query (Catalog)
    SELECT TOP (@Limit)
        'Brands' AS Category,
        CONCAT(b.Name, ' (Catalog)') AS Title,
        CONCAT((SELECT COUNT(*) FROM dbo.v_VisibleProducts p WHERE p.BrandId = b.Id), ' Helmet Models in Catalog') AS Subtitle,
        CONCAT('/Pages/Admin/Catalog/Catalog.aspx?brand=', b.Name) AS Url,
        'Catalog' AS Badge
    FROM dbo.Brands b
    WHERE b.Name LIKE '%' + @Query + '%'

    UNION ALL

    -- 2b. Brands Matching Query (Inventory)
    SELECT TOP (@Limit)
        'Brands' AS Category,
        CONCAT(b.Name, ' (Inventory)') AS Title,
        CONCAT((SELECT ISNULL(SUM(i.CurrentStock - i.ReservedStock), 0) FROM dbo.ProductVariants v JOIN dbo.ProductColors pc ON pc.Id = v.ProductColorId JOIN dbo.Products p ON p.Id = pc.ProductId LEFT JOIN dbo.Inventories i ON i.VariantId = v.Id WHERE p.BrandId = b.Id), ' Units Available Stock') AS Subtitle,
        CONCAT('/Pages/Admin/Inventory/Inventory.aspx?brand=', b.Name) AS Url,
        'Inventory' AS Badge
    FROM dbo.Brands b
    WHERE b.Name LIKE '%' + @Query + '%'

    UNION ALL

    -- 3a. Categories Matching Query (Catalog)
    SELECT TOP (@Limit)
        'Categories' AS Category,
        CONCAT(cat.Name, ' (Catalog)') AS Title,
        CONCAT((SELECT COUNT(*) FROM dbo.v_VisibleProducts p WHERE p.CategoryId = cat.Id), ' Helmet Models in Catalog') AS Subtitle,
        CONCAT('/Pages/Admin/Catalog/Catalog.aspx?category=', cat.Name) AS Url,
        'Catalog' AS Badge
    FROM dbo.Categories cat
    WHERE cat.Name LIKE '%' + @Query + '%'

    UNION ALL

    -- 3b. Categories Matching Query (Inventory)
    SELECT TOP (@Limit)
        'Categories' AS Category,
        CONCAT(cat.Name, ' (Inventory)') AS Title,
        CONCAT((SELECT ISNULL(SUM(i.CurrentStock - i.ReservedStock), 0) FROM dbo.ProductVariants v JOIN dbo.ProductColors pc ON pc.Id = v.ProductColorId JOIN dbo.Products p ON p.Id = pc.ProductId LEFT JOIN dbo.Inventories i ON i.VariantId = v.Id WHERE p.CategoryId = cat.Id), ' Units Available Stock') AS Subtitle,
        CONCAT('/Pages/Admin/Inventory/Inventory.aspx?category=', cat.Name) AS Url,
        'Inventory' AS Badge
    FROM dbo.Categories cat
    WHERE cat.Name LIKE '%' + @Query + '%'

    UNION ALL

    -- 4. Catalog Models
    SELECT TOP (@Limit)
        'Catalog' AS Category,
        CONCAT(b.Name, ' ', p.Name) AS Title,
        CONCAT(cat.Name, NCHAR(32), NCHAR(8226), NCHAR(32), 'Base: ', NCHAR(8369), FORMAT(p.BasePrice, 'N2')) AS Subtitle,
        CONCAT('/Pages/Admin/Catalog/Catalog.aspx?id=', p.Id) AS Url,
        b.Name AS Badge
    FROM dbo.v_VisibleProducts p
    JOIN dbo.Brands b ON b.Id = p.BrandId
    JOIN dbo.Categories cat ON cat.Id = p.CategoryId
    WHERE p.Name LIKE '%' + @Query + '%'
       OR b.Name LIKE '%' + @Query + '%'
       OR cat.Name LIKE '%' + @Query + '%'
       OR CONCAT(b.Name, ' ', p.Name) LIKE '%' + @Query + '%'

    UNION ALL

    -- 4. Inventory Variants (Color, Size, SKU)
    SELECT TOP (@Limit)
        'Inventory' AS Category,
        CONCAT(b.Name, ' ', p.Name, ' (', c.Color, ' - ', v.Size, ')') AS Title,
        CONCAT('Stock: ', ISNULL(i.CurrentStock,0), ' units', NCHAR(32), NCHAR(8226), NCHAR(32), 'SKU: ', v.SKU) AS Subtitle,
        CONCAT('/Pages/Admin/Inventory/Inventory.aspx?q=', v.SKU) AS Url,
        CASE WHEN ISNULL(i.CurrentStock,0) <= 0 THEN 'Out of Stock' 
             WHEN ISNULL(i.CurrentStock,0) <= ISNULL(i.ReorderPoint,3) THEN 'Low Stock' 
             ELSE 'In Stock' END AS Badge
    FROM dbo.v_VisibleProductVariants v
    JOIN dbo.v_VisibleProductColors c ON c.Id = v.ProductColorId
    JOIN dbo.v_VisibleProducts p ON p.Id = c.ProductId
    JOIN dbo.Brands b ON b.Id = p.BrandId
    LEFT JOIN dbo.v_VisibleInventories i ON i.VariantId = v.Id
    WHERE p.Name LIKE '%' + @Query + '%'
       OR b.Name LIKE '%' + @Query + '%'
       OR CONCAT(b.Name, ' ', p.Name) LIKE '%' + @Query + '%'
       OR CONCAT(b.Name, ' ', p.Name, ' ', c.Color) LIKE '%' + @Query + '%'
       OR v.SKU LIKE '%' + @Query + '%'
       OR c.Color LIKE '%' + @Query + '%'

    UNION ALL

    -- 5. Orders
    SELECT TOP (@Limit)
        'Orders' AS Category,
        CONCAT(o.OrderNumber, ' - ', o.CustomerName) AS Title,
        CONCAT(NCHAR(8369), FORMAT(o.TotalAmount, 'N2'), NCHAR(32), NCHAR(8226), NCHAR(32), o.Status, NCHAR(32), NCHAR(8226), NCHAR(32), o.OrderSource) AS Subtitle,
        CONCAT('/Pages/Admin/Orders/Orders.aspx?q=', o.OrderNumber) AS Url,
        o.Status AS Badge
    FROM dbo.Orders o
    WHERE o.OrderNumber LIKE '%' + @Query + '%'
       OR o.CustomerName LIKE '%' + @Query + '%'
       OR o.CustomerEmail LIKE '%' + @Query + '%'
       OR o.CustomerPhone LIKE '%' + @Query + '%'

    UNION ALL

    -- 6. Users
    SELECT TOP (@Limit)
        'Users' AS Category,
        CONCAT(u.FirstName, N' ', u.LastName) AS Title,
        CONCAT(u.Email, NCHAR(32), NCHAR(8226), NCHAR(32), ISNULL(u.PhoneNumber, 'No phone')) AS Subtitle,
        CONCAT('/Pages/Admin/Users/Users.aspx?q=', u.Email) AS Url,
        r.Name AS Badge
    FROM dbo.Users u
    JOIN dbo.Roles r ON r.Id = u.RoleId
    WHERE CONCAT(u.FirstName, N' ', u.LastName) LIKE '%' + @Query + '%'
       OR u.Email LIKE '%' + @Query + '%'
       OR u.PhoneNumber LIKE '%' + @Query + '%'

    UNION ALL

    -- 7. Vouchers
    SELECT TOP (@Limit)
        'Vouchers' AS Category,
        v.Code AS Title,
        CONCAT(
            CASE WHEN v.DiscountType = 'PERCENTAGE' THEN CONCAT(FORMAT(v.DiscountValue, 'G29'), '% OFF')
                 ELSE CONCAT(NCHAR(8369), FORMAT(v.DiscountValue, 'N2'), ' OFF') END,
            NCHAR(32), NCHAR(8226), NCHAR(32),
            (SELECT COUNT(*) FROM dbo.VoucherRedemptions r WHERE r.VoucherId = v.Id AND r.ReleasedAt IS NULL), ' redeemed',
            CASE WHEN v.MinimumSpend > 0 THEN CONCAT(NCHAR(32), NCHAR(8226), NCHAR(32), 'Min. ', NCHAR(8369), FORMAT(v.MinimumSpend, 'N2')) ELSE '' END
        ) AS Subtitle,
        CONCAT('/Pages/Admin/Vouchers/Vouchers.aspx?q=', v.Code) AS Url,
        CASE WHEN v.IsActive = 1 AND (v.ExpiresAt IS NULL OR v.ExpiresAt > SYSUTCDATETIME()) AND (v.UsageLimit IS NULL OR (SELECT COUNT(*) FROM dbo.VoucherRedemptions r WHERE r.VoucherId = v.Id AND r.ReleasedAt IS NULL) < v.UsageLimit) THEN 'Active'
             ELSE 'Inactive' END AS Badge
    FROM dbo.Vouchers v
    WHERE v.Code LIKE '%' + @Query + '%'
       OR v.DiscountType LIKE '%' + @Query + '%'
       OR CAST(v.DiscountValue AS NVARCHAR(20)) LIKE '%' + @Query + '%'

    UNION ALL

    -- 8. Reviews
    SELECT TOP (@Limit)
        'Reviews' AS Category,
        CONCAT(r.ReviewerName, ' - ', p.Name, ' (', r.Rating, NCHAR(9733), ')') AS Title,
        CONCAT(
            ISNULL(r.Title, 'Review'), NCHAR(32), NCHAR(8226), NCHAR(32),
            SUBSTRING(r.Comment, 1, 60),
            CASE WHEN LEN(r.Comment) > 60 THEN '...' ELSE '' END
        ) AS Subtitle,
        CONCAT('/Pages/Admin/Reviews/Reviews.aspx?q=', r.ReviewerName) AS Url,
        CASE WHEN r.IsHidden = 1 THEN 'Hidden'
             ELSE 'Published' END AS Badge
    FROM dbo.ProductReviews r
    JOIN dbo.Products p ON p.Id = r.ProductId
    WHERE r.ReviewerName LIKE '%' + @Query + '%'
       OR p.Name LIKE '%' + @Query + '%'
       OR ISNULL(r.Title, '') LIKE '%' + @Query + '%'
       OR r.Comment LIKE '%' + @Query + '%'

    UNION ALL

    -- 9. Returns
    SELECT TOP (@Limit)
        'Returns' AS Category,
        CONCAT(ret.RmaNumber, ' - ', o.CustomerName) AS Title,
        CONCAT(
            ret.RequestType, NCHAR(32), NCHAR(8226), NCHAR(32),
            ret.Reason, NCHAR(32), NCHAR(8226), NCHAR(32),
            o.OrderNumber
        ) AS Subtitle,
        CONCAT('/Pages/Admin/Returns/Returns.aspx?q=', ret.RmaNumber) AS Url,
        ret.Status AS Badge
    FROM dbo.ReturnRequests ret
    JOIN dbo.Orders o ON o.Id = ret.OrderId
    WHERE ret.RmaNumber LIKE '%' + @Query + '%'
       OR o.CustomerName LIKE '%' + @Query + '%'
       OR o.OrderNumber LIKE '%' + @Query + '%'
       OR ret.Reason LIKE '%' + @Query + '%'
       OR ret.RequestType LIKE '%' + @Query + '%';
END;

GO

-- Stored Procedure (21): sp_AdminInventoryProducts
-- ----------------------------------------------------------------------------
-- 10. Update Procedure: dbo.sp_AdminInventoryProducts
-- ----------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_AdminInventoryProducts
    @Search NVARCHAR(200) = NULL,
    @Brand NVARCHAR(100) = NULL,
    @Category NVARCHAR(100) = NULL,
    @StockStatus NVARCHAR(50) = 'all'
AS
BEGIN
    SET NOCOUNT ON;
    SET @Search = NULLIF(LTRIM(RTRIM(@Search)), N'');
    SET @Brand = NULLIF(LTRIM(RTRIM(@Brand)), N'');
    SET @Category = NULLIF(LTRIM(RTRIM(@Category)), N'');
    IF @Brand = 'all' SET @Brand = NULL;
    IF @Category = 'all' SET @Category = NULL;
    IF @StockStatus IS NULL OR LTRIM(RTRIM(@StockStatus)) = '' SET @StockStatus = 'all';

    SELECT 
        p.Id AS ProductId,
        p.Name AS ProductName,
        p.Slug,
        b.Id AS BrandId,
        b.Name AS BrandName,
        c.Id AS CategoryId,
        c.Name AS CategoryName,
        p.BasePrice,
        p.DiscountPercentage,
        CAST(p.BasePrice * (1.0 - (p.DiscountPercentage / 100.0)) AS DECIMAL(18,2)) AS EffectivePrice,
        p.MainImageUrl,
        p.IsActive,
        ISNULL(SUM(i.CurrentStock), 0) AS TotalStock,
        ISNULL(SUM(i.ReservedStock), 0) AS ReservedStock,
        ISNULL(SUM(i.CurrentStock), 0) - ISNULL(SUM(i.ReservedStock), 0) AS AvailableStock,
        COUNT(DISTINCT pv.Id) AS VariantCount,
        ISNULL(MIN(pv.SKU), N'HC-DEFAULT') AS SampleSKU,
        CASE 
            WHEN ISNULL(SUM(i.CurrentStock), 0) <= 0 THEN 'out_of_stock'
            WHEN ISNULL(SUM(i.CurrentStock), 0) <= 15 THEN 'low_stock'
            ELSE 'in_stock'
        END AS StockStatus
    FROM dbo.v_VisibleProducts p
    INNER JOIN dbo.Brands b ON p.BrandId = b.Id
    INNER JOIN dbo.Categories c ON p.CategoryId = c.Id
    LEFT JOIN dbo.v_VisibleProductColors pc ON pc.ProductId = p.Id
    LEFT JOIN dbo.v_VisibleProductVariants pv ON pv.ProductColorId = pc.Id AND pv.IsActive = 1
    LEFT JOIN dbo.v_VisibleInventories i ON i.VariantId = pv.Id
    WHERE (@Search IS NULL OR p.Name LIKE N'%' + @Search + N'%' OR b.Name LIKE N'%' + @Search + N'%' OR pv.SKU LIKE N'%' + @Search + N'%')
      AND (@Brand IS NULL OR b.Name = @Brand)
      AND (@Category IS NULL OR c.Name = @Category OR c.Slug = @Category)
    GROUP BY p.Id, p.Name, p.Slug, b.Id, b.Name, c.Id, c.Name, p.BasePrice, p.DiscountPercentage, p.MainImageUrl, p.IsActive
    HAVING (@StockStatus = 'all')
        OR (@StockStatus = 'in_stock' AND ISNULL(SUM(i.CurrentStock), 0) > 15)
        OR (@StockStatus = 'low_stock' AND ISNULL(SUM(i.CurrentStock), 0) > 0 AND ISNULL(SUM(i.CurrentStock), 0) <= 15)
        OR (@StockStatus = 'out_of_stock' AND ISNULL(SUM(i.CurrentStock), 0) <= 0)
    ORDER BY p.Id ASC;
END;

GO

-- Stored Procedure (22): sp_AdminInventoryReport
CREATE OR ALTER PROCEDURE dbo.sp_AdminInventoryReport
AS
BEGIN
    SET NOCOUNT ON;
    SELECT b.Name AS Brand, COUNT(*) AS VariantCount, SUM(i.CurrentStock) AS OnHandStock,
           SUM(i.CurrentStock - i.ReservedStock) AS AvailableStock,
           SUM(CASE WHEN i.IsLowStock = 1 THEN 1 ELSE 0 END) AS LowStockCount
    FROM dbo.v_VisibleInventories i JOIN dbo.v_VisibleProductVariants v ON v.Id = i.VariantId
    JOIN dbo.v_VisibleProductColors c ON c.Id = v.ProductColorId
    JOIN dbo.v_VisibleProducts p ON p.Id = c.ProductId JOIN dbo.Brands b ON b.Id = p.BrandId
    GROUP BY b.Name ORDER BY b.Name;
END;

GO

-- Stored Procedure (23): sp_AdminInventoryTrend
CREATE OR ALTER PROCEDURE dbo.sp_AdminInventoryTrend
    @StartDate DATETIME2,
    @EndDate DATETIME2
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @StartCutoff DATETIME2 = CONVERT(DATETIME2, CONVERT(DATE, @StartDate));
    DECLARE @EndExclusive DATETIME2 = DATEADD(DAY, 1, CONVERT(DATETIME2, CONVERT(DATE, @EndDate)));

    IF @StartCutoff >= @EndExclusive
        THROW 52130, N'The inventory trend start date must be on or before the end date.', 1;

    ;WITH InventorySnapshots AS
    (
        SELECT
            i.VariantId,
            v.CreatedAt,
            p.IsActive AS ProductIsActive,
            v.IsActive AS VariantIsActive,
            CASE WHEN v.CreatedAt >= @StartCutoff THEN 0
                 ELSE i.CurrentStock - ISNULL(SUM(CASE WHEN l.CreatedAt >= @StartCutoff THEN l.QuantityChanged ELSE 0 END), 0)
            END AS StartStock,
            CASE WHEN v.CreatedAt >= @EndExclusive THEN 0
                 ELSE i.CurrentStock - ISNULL(SUM(CASE WHEN l.CreatedAt >= @EndExclusive THEN l.QuantityChanged ELSE 0 END), 0)
            END AS EndStock
        FROM dbo.v_VisibleInventories i
        JOIN dbo.v_VisibleProductVariants v ON v.Id = i.VariantId
        JOIN dbo.v_VisibleProductColors c ON c.Id = v.ProductColorId
        JOIN dbo.v_VisibleProducts p ON p.Id = c.ProductId
        LEFT JOIN dbo.v_VisibleStockAuditLogs l ON l.VariantId = i.VariantId
        GROUP BY i.VariantId, i.CurrentStock, v.CreatedAt, p.IsActive, v.IsActive
    )
    SELECT
        CONVERT(INT, ISNULL(SUM(StartStock), 0)) AS StartTotalUnits,
        CONVERT(INT, ISNULL(SUM(EndStock), 0)) AS EndTotalUnits,
        CONVERT(INT, ISNULL(SUM(CASE WHEN CreatedAt < @StartCutoff AND ProductIsActive = 1 AND VariantIsActive = 1 THEN 1 ELSE 0 END), 0)) AS StartActiveSkus,
        CONVERT(INT, ISNULL(SUM(CASE WHEN CreatedAt < @EndExclusive AND ProductIsActive = 1 AND VariantIsActive = 1 THEN 1 ELSE 0 END), 0)) AS EndActiveSkus
    FROM InventorySnapshots;
END;

GO

-- Stored Procedure (24): sp_AdminInventoryVariants
-- ----------------------------------------------------------------------------
-- 1. Procedure: dbo.sp_AdminInventoryVariants
-- ----------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_AdminInventoryVariants
    @Search NVARCHAR(200) = NULL,
    @Brand NVARCHAR(100) = NULL,
    @Category NVARCHAR(100) = NULL,
    @StockStatus NVARCHAR(50) = N'all',
    @ProductId INT = NULL,
    @VariantId INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @Search = NULLIF(LTRIM(RTRIM(@Search)), N'');
    SET @Brand = NULLIF(LTRIM(RTRIM(@Brand)), N'');
    SET @Category = NULLIF(LTRIM(RTRIM(@Category)), N'');
    IF @Brand = N'all' SET @Brand = NULL;
    IF @Category = N'all' SET @Category = NULL;
    IF @StockStatus IS NULL OR LTRIM(RTRIM(@StockStatus)) = N'' SET @StockStatus = N'all';

    SELECT 
        v.Id AS VariantId, 
        p.Id AS ProductId, 
        b.Name AS BrandName,
        p.Name AS ProductName, 
        cat.Name AS CategoryName, 
        c.Color, 
        c.ColorHex,
        v.Size, 
        ISNULL(i.CurrentStock, 0) AS CurrentStock,
        ISNULL(i.ReservedStock, 0) AS ReservedStock,
        ISNULL(i.CurrentStock, 0) - ISNULL(i.ReservedStock, 0) AS AvailableStock,
        ISNULL(i.ReorderPoint, 3) AS ReorderPoint,
        dbo.fn_CalculateEffectivePrice(p.BasePrice, v.PriceAdjustment,
            p.DiscountPercentage, p.DiscountType, p.DiscountAmount,
            p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive) AS EffectivePrice,
        v.SKU, 
        p.MainImageUrl,
        CASE 
            WHEN ISNULL(i.CurrentStock, 0) - ISNULL(i.ReservedStock, 0) <= 0 THEN N'out_of_stock'
            WHEN ISNULL(i.CurrentStock, 0) - ISNULL(i.ReservedStock, 0) <= ISNULL(i.ReorderPoint, 3) THEN N'low_stock'
            ELSE N'in_stock' 
        END AS StockStatus,
        v.IsActive,
        p.IsActive AS ProductIsActive,
        p.PublicationStatus
    FROM dbo.ProductVariants v
    JOIN dbo.ProductColors c ON c.Id = v.ProductColorId
    JOIN dbo.Products p ON p.Id = c.ProductId
    JOIN dbo.Brands b ON b.Id = p.BrandId
    JOIN dbo.Categories cat ON cat.Id = p.CategoryId
    LEFT JOIN dbo.Inventories i ON i.VariantId = v.Id
    WHERE (@ProductId IS NULL OR p.Id = @ProductId)
      AND (@VariantId IS NULL OR v.Id = @VariantId)
      AND (@Search IS NULL OR p.Name LIKE N'%' + @Search + N'%'
           OR b.Name LIKE N'%' + @Search + N'%' OR cat.Name LIKE N'%' + @Search + N'%'
           OR v.SKU LIKE N'%' + @Search + N'%' OR c.Color LIKE N'%' + @Search + N'%'
           OR CONCAT(b.Name, N' ', p.Name) LIKE N'%' + @Search + N'%'
           OR CONCAT(b.Name, N' ', p.Name, N' ', c.Color) LIKE N'%' + @Search + N'%'
           OR CONCAT(b.Name, N' ', p.Name, N' ', c.Color, N' ', v.Size) LIKE N'%' + @Search + N'%'
           OR CONCAT(p.Name, N' ', c.Color) LIKE N'%' + @Search + N'%')
      AND (@Brand IS NULL OR b.Name = @Brand)
      AND (@Category IS NULL OR cat.Name = @Category OR cat.Slug = @Category)
      AND (
           (@StockStatus = N'all')
           OR (@StockStatus = N'active' AND v.IsActive = 1)
           OR (@StockStatus = N'inactive' AND v.IsActive = 0)
           OR (@StockStatus = N'in_stock' AND ISNULL(i.CurrentStock, 0) - ISNULL(i.ReservedStock, 0) > ISNULL(i.ReorderPoint, 3))
           OR (@StockStatus = N'low_stock' AND ISNULL(i.CurrentStock, 0) - ISNULL(i.ReservedStock, 0) BETWEEN 1 AND ISNULL(i.ReorderPoint, 3))
           OR (@StockStatus = N'out_of_stock' AND ISNULL(i.CurrentStock, 0) - ISNULL(i.ReservedStock, 0) <= 0)
      )
    ORDER BY b.Name, p.Name, c.Color, v.Size;
END;

GO

-- Stored Procedure (25): sp_AdminModerateReview
CREATE OR ALTER PROCEDURE dbo.sp_AdminModerateReview @ReviewId INT, @IsHidden BIT
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.ProductReviews SET IsHidden = @IsHidden WHERE Id = @ReviewId;
    IF @@ROWCOUNT = 0 THROW 52007, N'Review not found.', 1;
    SELECT @ReviewId AS Id, @IsHidden AS IsHidden;
END;

GO

-- Stored Procedure (26): sp_AdminOrders
-- 1. STORED PROCEDURE: sp_AdminOrders
-- Updated: ItemCount uses SUM(oi.Quantity)
-- =====================================================================================
CREATE OR ALTER PROCEDURE dbo.sp_AdminOrders
    @Search NVARCHAR(100) = NULL,
    @Status NVARCHAR(50) = NULL,
    @Source NVARCHAR(30) = NULL,
    @Limit INT = 100,
    @OrderDate DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;

    SELECT TOP (@Limit)
        o.Id,
        o.OrderNumber,
        o.CustomerName,
        o.CustomerEmail,
        o.CustomerPhone,
        o.OrderSource,
        o.Status,
        o.TotalAmount,
        o.CreatedAt,
        o.ShippingMethod,
        o.ShippingFee,
        o.ShippingRegion,
        o.ShippingAddress,
        o.ShippingBarangay,
        o.ShippingCity,
        o.ShippingProvince,
        o.ShippingPostalCode,
        o.Courier,
        o.TrackingNumber,
        o.DeliveryNotes,
        ISNULL((SELECT SUM(oi.Quantity) FROM dbo.OrderItems oi WHERE oi.OrderId = o.Id), 0) AS ItemCount,
        (SELECT TOP 1 p.Status FROM dbo.Payments p WHERE p.OrderId = o.Id ORDER BY p.Id DESC) AS PaymentStatus,
        (SELECT TOP 1 p.PaymentGateway FROM dbo.Payments p WHERE p.OrderId = o.Id ORDER BY p.Id DESC) AS PaymentMethod
    FROM dbo.Orders o
    WHERE (@Status IS NULL OR o.Status = @Status)
      AND (@Source IS NULL OR o.OrderSource = @Source)
      AND (@OrderDate IS NULL OR (o.CreatedAt >= @OrderDate AND o.CreatedAt < DATEADD(DAY, 1, @OrderDate)))
      AND (@Search IS NULL OR o.OrderNumber LIKE N'%' + @Search + N'%'
           OR o.CustomerName LIKE N'%' + @Search + N'%'
           OR o.CustomerEmail LIKE N'%' + @Search + N'%'
           OR o.TrackingNumber LIKE N'%' + @Search + N'%'
           OR o.ShippingCity LIKE N'%' + @Search + N'%'
           OR EXISTS (SELECT 1 FROM dbo.Payments py WHERE py.OrderId = o.Id AND py.GatewayReference LIKE N'%' + @Search + N'%'))
    ORDER BY o.CreatedAt DESC, o.Id DESC;
END;

GO

-- Stored Procedure (27): sp_AdminPayments
CREATE OR ALTER PROCEDURE dbo.sp_AdminPayments @Limit INT = 100
AS
BEGIN
    SET NOCOUNT ON;
    SELECT TOP (@Limit) p.Id, o.OrderNumber, p.PaymentGateway, p.GatewayReference,
           p.Amount, p.Status, p.PaidAt, p.CreatedAt
    FROM dbo.Payments p JOIN dbo.Orders o ON o.Id = p.OrderId
    ORDER BY p.CreatedAt DESC, p.Id DESC;
END;

GO

-- Stored Procedure (28): sp_AdminProcessReturnRequest
CREATE OR ALTER PROCEDURE dbo.sp_AdminProcessReturnRequest
    @RmaId INT, @NewStatus NVARCHAR(30), @ResolutionType NVARCHAR(30) = NULL,
    @RefundAmount DECIMAL(18,2) = NULL, @RestockItem BIT = 0, @AdminNotes NVARCHAR(1000) = NULL,
    @ProcessedBy INT = NULL, @Success BIT OUTPUT, @ErrorMessage NVARCHAR(255) OUTPUT,
    @ExchangeVariantId INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRY
        BEGIN TRANSACTION;
        IF NOT EXISTS (SELECT 1 FROM dbo.Users u JOIN dbo.Roles r ON r.Id = u.RoleId
            WHERE u.Id = @ProcessedBy AND u.IsActive = 1 AND r.Name IN (N'Admin', N'Staff'))
            THROW 55010, N'Staff authorization is required.', 1;
        DECLARE @OldStatus NVARCHAR(30), @Type NVARCHAR(20), @ItemId INT, @OrderId INT, @Restocked BIT,
            @Number NVARCHAR(30), @VariantId INT, @ReplacementId INT, @Quantity INT, @OldStock INT, @NetItem DECIMAL(18,2);
        SELECT @OldStatus = Status, @Type = RequestType, @ItemId = OrderItemId, @OrderId = OrderId,
            @Restocked = Restocked, @Number = RmaNumber, @ReplacementId = ExchangeVariantId
        FROM dbo.ReturnRequests WITH (UPDLOCK, ROWLOCK) WHERE Id = @RmaId;
        IF @OldStatus IS NULL THROW 55011, N'Return request not found.', 1;
        SET @ReplacementId = COALESCE(@ExchangeVariantId, @ReplacementId);
        IF NOT ((@OldStatus = N'Pending' AND @NewStatus IN (N'Approved', N'Rejected', N'Cancelled')) OR
            (@OldStatus = N'Approved' AND @NewStatus IN (N'Received', N'Rejected', N'Cancelled')) OR
            (@OldStatus = N'Received' AND @NewStatus IN (N'Completed', N'Rejected', N'Cancelled')))
            THROW 55012, N'Approve and receive the item before completing its resolution.', 1;
        SELECT @VariantId = oi.VariantId, @Quantity = oi.Quantity,
            @NetItem = ROUND(oi.TotalPrice * (o.Subtotal - o.DiscountAmount) / NULLIF(o.Subtotal, 0), 2)
        FROM dbo.OrderItems oi JOIN dbo.Orders o ON o.Id = oi.OrderId WHERE oi.Id = @ItemId;
        SET @ResolutionType = COALESCE(@ResolutionType, CASE WHEN @Type = N'EXCHANGE' THEN N'REPLACEMENT' ELSE N'REFUND' END);
        IF (@Type = N'EXCHANGE' AND @ResolutionType <> N'REPLACEMENT') OR (@Type = N'RETURN' AND @ResolutionType <> N'REFUND')
            THROW 55013, N'Use replacement for exchanges and refund for returns.', 1;
        SET @RefundAmount = CASE WHEN @Type = N'EXCHANGE' THEN 0 ELSE COALESCE(@RefundAmount, @NetItem, 0) END;
        IF @RefundAmount < 0 OR @RefundAmount > ISNULL(@NetItem, 0)
            THROW 55014, N'Refund cannot exceed the discounted item amount.', 1;
        IF @RestockItem = 1 AND @NewStatus <> N'Completed'
            THROW 55015, N'Restock only after inspection when completing the resolution.', 1;
        IF @NewStatus = N'Completed' AND NULLIF(LTRIM(RTRIM(@AdminNotes)), N'') IS NULL
            THROW 55016, N'Record manual refund or replacement handover confirmation in notes.', 1;
        IF @NewStatus = N'Completed'
        BEGIN
            -- Lock both variants in a stable order for concurrent exchanges.
            SELECT @OldStock = CurrentStock FROM dbo.Inventories WITH (UPDLOCK, ROWLOCK)
            WHERE VariantId = CASE WHEN @ReplacementId < @VariantId THEN @ReplacementId ELSE @VariantId END;
            IF @ReplacementId IS NOT NULL
                SELECT @OldStock = CurrentStock FROM dbo.Inventories WITH (UPDLOCK, ROWLOCK)
                WHERE VariantId = CASE WHEN @ReplacementId < @VariantId THEN @VariantId ELSE @ReplacementId END;
            IF @RestockItem = 1 AND @Restocked = 0
            BEGIN
                SELECT @OldStock = CurrentStock FROM dbo.Inventories WITH (UPDLOCK, ROWLOCK) WHERE VariantId = @VariantId;
                IF @OldStock IS NULL THROW 55017, N'Return inventory is missing.', 1;
                UPDATE dbo.Inventories WITH (UPDLOCK, ROWLOCK) SET CurrentStock = CurrentStock + @Quantity, UpdatedAt = SYSUTCDATETIME() WHERE VariantId = @VariantId;
                INSERT dbo.StockAuditLogs(VariantId, UserId, ChangeType, PreviousStock, QuantityChanged, ReferenceNumber, Notes)
                VALUES(@VariantId, @ProcessedBy, N'RETURN', @OldStock, @Quantity, @Number, N'Inspected merchandise returned to sellable inventory.');
                SET @Restocked = 1;
            END;
            IF @Type = N'EXCHANGE'
            BEGIN
                IF @ReplacementId IS NULL THROW 55018, N'Choose a replacement variant before completing the exchange.', 1;
                IF NOT EXISTS (SELECT 1 FROM dbo.v_VisibleProductVariants v JOIN dbo.v_VisibleProductColors pc ON pc.Id = v.ProductColorId
                    JOIN dbo.v_VisibleProducts p ON p.Id = pc.ProductId JOIN dbo.OrderItems oi ON oi.Id = @ItemId
                    WHERE v.Id = @ReplacementId AND dbo.fn_CalculateEffectivePrice(p.BasePrice, v.PriceAdjustment, p.DiscountPercentage,
                        p.DiscountType, p.DiscountAmount, p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive) = oi.UnitPrice
                    AND p.Id = (SELECT originalColor.ProductId FROM dbo.ProductVariants original
                        JOIN dbo.ProductColors originalColor ON originalColor.Id = original.ProductColorId WHERE original.Id = @VariantId))
                    THROW 55019, N'This academic workflow supports equal-price replacements only.', 1;
                SELECT @OldStock = CurrentStock FROM dbo.Inventories WITH (UPDLOCK, ROWLOCK) WHERE VariantId = @ReplacementId;
                UPDATE dbo.Inventories WITH (UPDLOCK, ROWLOCK) SET CurrentStock = CurrentStock - @Quantity, UpdatedAt = SYSUTCDATETIME()
                WHERE VariantId = @ReplacementId AND CurrentStock - ReservedStock >= @Quantity;
                IF @@ROWCOUNT <> 1 THROW 55020, N'Replacement has insufficient available stock.', 1;
                INSERT dbo.StockAuditLogs(VariantId, UserId, ChangeType, PreviousStock, QuantityChanged, ReferenceNumber, Notes)
                VALUES(@ReplacementId, @ProcessedBy, N'ADJUSTMENT', @OldStock, -@Quantity, @Number, N'Equal-price exchange replacement handed over.');
            END;
        END;
        UPDATE dbo.ReturnRequests SET Status = @NewStatus, ResolutionType = @ResolutionType, RefundAmount = @RefundAmount,
            ExchangeVariantId = CASE WHEN @Type = N'EXCHANGE' THEN @ReplacementId ELSE NULL END,
            Restocked = @Restocked, AdminNotes = @AdminNotes, ProcessedBy = @ProcessedBy, UpdatedAt = SYSUTCDATETIME() WHERE Id = @RmaId;
        IF @NewStatus = N'Completed' AND @ReplacementId IS NOT NULL
        BEGIN
            UPDATE a SET IsDismissed = 1, DismissedAt = SYSUTCDATETIME()
            FROM dbo.RestockAlerts a JOIN dbo.Inventories i ON i.Id = a.InventoryId
            WHERE i.VariantId = @ReplacementId AND a.IsDismissed = 0 AND i.IsLowStock = 0;
            INSERT dbo.RestockAlerts(InventoryId, Severity)
            SELECT i.Id, CASE WHEN i.CurrentStock - i.ReservedStock <= 0 THEN N'CRITICAL_ZERO' ELSE N'LOW_STOCK' END
            FROM dbo.Inventories i WITH (UPDLOCK, ROWLOCK) WHERE i.VariantId = @ReplacementId AND i.IsLowStock = 1
                AND NOT EXISTS (SELECT 1 FROM dbo.RestockAlerts a WITH (UPDLOCK, HOLDLOCK) WHERE a.InventoryId = i.Id AND a.IsDismissed = 0);
        END;
        EXEC dbo.sp_RefreshOrderStockAlerts @OrderId;
        COMMIT TRANSACTION;
        SET @Success = 1; SET @ErrorMessage = NULL;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        SET @Success = 0; SET @ErrorMessage = ERROR_MESSAGE();
    END CATCH;
END;

GO

-- Stored Procedure (29): sp_AdminRecentActivity
-- 3. STORED PROCEDURE: sp_AdminRecentActivity
-- Updates Review reference format to REV-<ReviewId> for targeted modal redirection
-- =====================================================================================
CREATE OR ALTER PROCEDURE dbo.sp_AdminRecentActivity 
    @Limit INT = 8,
    @Offset INT = 0
AS
BEGIN
    SET NOCOUNT ON;

    SELECT ActivityType, Reference, Detail, Actor, ActorRole, CreatedAt
    FROM (
        -- 1. Orders Placed & Status Updates
        SELECT 
            N'Order' AS ActivityType,
            o.OrderNumber AS Reference,
            CONCAT(
                CASE 
                    WHEN o.Status = N'PendingPayment' THEN N'Awaiting payment for '
                    WHEN o.Status = N'Processing' THEN N'Placed order for '
                    WHEN o.Status = N'ReadyForPickup' THEN N'Ready for pickup: '
                    WHEN o.Status = N'Shipped' THEN N'Dispatched for delivery: '
                    WHEN o.Status = N'Delivered' THEN N'Delivered to customer: '
                    WHEN o.Status = N'Completed' THEN N'Completed order: '
                    WHEN o.Status = N'Cancelled' THEN N'Cancelled order: '
                    ELSE CONCAT(o.Status, N': ')
                END,
                ISNULL((
                    SELECT STRING_AGG(CONCAT(p.Name, N' (', pc.Color, N', ', pv.Size, N') x', oi.Quantity), N', ')
                    FROM dbo.OrderItems oi
                    JOIN dbo.ProductVariants pv ON pv.Id = oi.VariantId
                    JOIN dbo.ProductColors pc ON pc.Id = pv.ProductColorId
                    JOIN dbo.Products p ON p.Id = pc.ProductId
                    WHERE oi.OrderId = o.Id
                ), N'Items'),
                N' &bull; ',
                CASE WHEN o.ShippingMethod = N'Pickup' THEN N'Store Pickup' ELSE N'Door-to-Door Delivery' END,
                N' &bull; ',
                CASE 
                    WHEN pay.Status = N'Completed' THEN CONCAT(N'Paid via ', CASE WHEN UPPER(ISNULL(pay.PaymentGateway, N'')) = N'HITPAY' THEN N'QRPh' ELSE ISNULL(pay.PaymentGateway, N'Online Payment') END, N' (PHP ', FORMAT(o.TotalAmount, N'N2'), N')')
                    WHEN pay.PaymentGateway = N'CashOnDelivery' THEN CONCAT(N'Cash on Delivery (Pending, PHP ', FORMAT(o.TotalAmount, N'N2'), N')')
                    ELSE CONCAT(CASE WHEN UPPER(ISNULL(pay.PaymentGateway, N'')) = N'HITPAY' THEN N'QRPh' ELSE ISNULL(pay.PaymentGateway, N'Payment') END, N' (PHP ', FORMAT(o.TotalAmount, N'N2'), N')')
                END
            ) AS Detail,
            ISNULL(NULLIF(o.CustomerName, N''), N'Store Customer') AS Actor,
            CASE 
                WHEN o.OrderSource IN (N'INSTORE_POS', N'IN_STORE') THEN N'Staff'
                WHEN r.Name = N'Admin' THEN N'Admin'
                WHEN r.Name = N'Staff' THEN N'Staff'
                ELSE N'Customer'
            END AS ActorRole,
            COALESCE(o.UpdatedAt, o.CreatedAt) AS CreatedAt
        FROM dbo.Orders o
        LEFT JOIN dbo.Users u ON u.Id = o.UserId
        LEFT JOIN dbo.Roles r ON r.Id = u.RoleId
        LEFT JOIN (
            SELECT OrderId, PaymentGateway, Status,
                   ROW_NUMBER() OVER(PARTITION BY OrderId ORDER BY Id DESC) as rn
            FROM dbo.Payments
        ) pay ON pay.OrderId = o.Id AND pay.rn = 1

        UNION ALL

        -- 2. Stock Movements (Restocks, manual adjustments, damaged stock write-offs)
        SELECT 
            N'Stock' AS ActivityType,
            COALESCE(l.ReferenceNumber, v.SKU) AS Reference,
            CONCAT(
                CASE 
                    WHEN l.ChangeType = N'RESTOCK' THEN N'Restocked '
                    WHEN l.ChangeType = N'ADJUSTMENT' AND l.QuantityChanged >= 0 THEN N'Stock increased (+ '
                    WHEN l.ChangeType = N'ADJUSTMENT' AND l.QuantityChanged < 0 THEN N'Stock adjusted (- '
                    WHEN l.ChangeType = N'DAMAGED' THEN N'Stock written off (- '
                    WHEN l.ChangeType = N'RETURN' THEN N'Returned stock incremented (+ '
                    ELSE CONCAT(l.ChangeType, N' ')
                END,
                p.Name, N' (', pc.Color, N', ', v.Size, N')',
                N' &bull; Change: ',
                CASE WHEN l.QuantityChanged > 0 THEN CONCAT(N'+', l.QuantityChanged) ELSE CAST(l.QuantityChanged AS NVARCHAR(10)) END,
                N' &bull; Current Level: ',
                l.PreviousStock + l.QuantityChanged, N' units'
            ) AS Detail,
            COALESCE(NULLIF(CONCAT(u.FirstName, N' ', u.LastName), N' '), N'Staff') AS Actor,
            CASE 
                WHEN r.Name = N'Admin' THEN N'Admin'
                WHEN r.Name = N'Customer' THEN N'Customer'
                ELSE N'Staff'
            END AS ActorRole,
            l.CreatedAt
        FROM dbo.StockAuditLogs l
        JOIN dbo.ProductVariants v ON v.Id = l.VariantId
        JOIN dbo.ProductColors pc ON pc.Id = v.ProductColorId
        JOIN dbo.Products p ON p.Id = pc.ProductId
        LEFT JOIN dbo.Users u ON u.Id = l.UserId
        LEFT JOIN dbo.Roles r ON r.Id = u.RoleId
        WHERE l.ChangeType IN (N'RESTOCK', N'ADJUSTMENT', N'DAMAGED', N'RETURN')

        UNION ALL

        -- 3. Return & Exchange RMAs (Submitted by Customer)
        SELECT 
            N'RMA' AS ActivityType,
            rma.RmaNumber AS Reference,
            CONCAT(
                N'Submitted ', 
                CASE WHEN rma.RequestType = N'RETURN' THEN N'Return request for refund' ELSE N'Exchange request' END,
                N' on Order #', o.OrderNumber,
                N' &bull; Item: ', p.Name, N' (', pc.Color, N', ', pv.Size, N')',
                N' &bull; Reason: ', rma.Reason,
                CASE WHEN rma.CustomerNotes IS NOT NULL AND LEN(rma.CustomerNotes) > 0 THEN CONCAT(N' &bull; Note: "', LEFT(rma.CustomerNotes, 50), N'..."') ELSE N'' END
            ) AS Detail,
            COALESCE(NULLIF(o.CustomerName, N''), NULLIF(CONCAT(u.FirstName, N' ', u.LastName), N' '), N'Customer') AS Actor,
            N'Customer' AS ActorRole,
            rma.CreatedAt
        FROM dbo.ReturnRequests rma
        JOIN dbo.Orders o ON o.Id = rma.OrderId
        JOIN dbo.OrderItems oi ON oi.Id = rma.OrderItemId
        JOIN dbo.ProductVariants pv ON pv.Id = oi.VariantId
        JOIN dbo.ProductColors pc ON pc.Id = pv.ProductColorId
        JOIN dbo.Products p ON p.Id = pc.ProductId
        LEFT JOIN dbo.Users u ON u.Id = rma.UserId

        UNION ALL

        -- 4. Return & Exchange RMAs (Resolved by Staff/Admin)
        SELECT 
            N'RMA' AS ActivityType,
            rma.RmaNumber AS Reference,
            CONCAT(
                N'Processed RMA: ', rma.Status,
                CASE 
                    WHEN rma.ResolutionType IS NOT NULL THEN CONCAT(N' (Resolution: ', rma.ResolutionType, N')') 
                    ELSE N'' 
                END,
                CASE 
                    WHEN rma.RefundAmount IS NOT NULL AND rma.RefundAmount > 0 THEN CONCAT(N' &bull; Refund: PHP ', FORMAT(rma.RefundAmount, N'N2')) 
                    ELSE N'' 
                END,
                N' on Order #', o.OrderNumber,
                CASE WHEN rma.Restocked = 1 THEN N' &bull; Item Restocked' ELSE N'' END
            ) AS Detail,
            COALESCE(NULLIF(CONCAT(pb.FirstName, N' ', pb.LastName), N' '), N'Staff Member') AS Actor,
            CASE WHEN pbr.Name = N'Admin' THEN N'Admin' ELSE N'Staff' END AS ActorRole,
            rma.UpdatedAt AS CreatedAt
        FROM dbo.ReturnRequests rma
        JOIN dbo.Orders o ON o.Id = rma.OrderId
        LEFT JOIN dbo.Users pb ON pb.Id = rma.ProcessedBy
        LEFT JOIN dbo.Roles pbr ON pbr.Id = pb.RoleId
        WHERE rma.Status IN (N'Approved', N'Rejected', N'Completed', N'Received')
          AND rma.ProcessedBy IS NOT NULL

        UNION ALL

        -- 5. Customer Product Reviews (Reference explicitly formatted as REV-<Id>)
        SELECT 
            N'Review' AS ActivityType,
            CONCAT(N'REV-', pr.Id) AS Reference,
            CONCAT(
                N'Reviewed ', p.Name,
                N' (', pr.Rating, N'/5 stars)',
                CASE WHEN pr.Title IS NOT NULL AND LEN(pr.Title) > 0 THEN CONCAT(N' &bull; "', pr.Title, N'"') ELSE N'' END,
                CASE WHEN pr.IsVerifiedPurchase = 1 THEN N' &bull; Verified Purchase' ELSE N'' END
            ) AS Detail,
            COALESCE(NULLIF(pr.ReviewerName, N''), N'Customer') AS Actor,
            N'Customer' AS ActorRole,
            pr.CreatedAt
        FROM dbo.ProductReviews pr
        JOIN dbo.Products p ON p.Id = pr.ProductId

        UNION ALL

        -- 6. Moderation Review Reports (Reference explicitly includes review id)
        SELECT 
            N'Review' AS ActivityType,
            CONCAT(N'Report #', rep.Id, N' (REV-', pr.Id, N')') AS Reference,
            CONCAT(
                N'Flagged review on ', p.Name,
                N' &bull; Reason: ', rep.Reason,
                CASE WHEN rep.Notes IS NOT NULL AND LEN(rep.Notes) > 0 THEN CONCAT(N' &bull; "', LEFT(rep.Notes, 40), N'..."') ELSE N'' END
            ) AS Detail,
            COALESCE(NULLIF(CONCAT(u.FirstName, N' ', u.LastName), N' '), N'Community Member') AS Actor,
            N'Customer' AS ActorRole,
            rep.CreatedAt
        FROM dbo.ReviewReports rep
        JOIN dbo.ProductReviews pr ON pr.Id = rep.ReviewId
        JOIN dbo.Products p ON p.Id = pr.ProductId
        LEFT JOIN dbo.Users u ON u.Id = rep.UserId

        UNION ALL

        -- 7. Payment Transactions (Completed payments and refunds) - labeled QRPh instead of HitPay
        SELECT 
            N'Payment' AS ActivityType,
            COALESCE(py.GatewayReference, o.OrderNumber) AS Reference,
            CONCAT(
                CASE 
                    WHEN py.Status = N'Completed' THEN N'Payment received via '
                    WHEN py.Status = N'Refunded' THEN N'Refund issued via '
                    WHEN py.Status = N'Failed' THEN N'Payment attempt failed on '
                    ELSE N'Payment updated on '
                END,
                CASE WHEN UPPER(ISNULL(py.PaymentGateway, N'')) = N'HITPAY' THEN N'QRPh' ELSE ISNULL(py.PaymentGateway, N'Payment Gateway') END,
                N' for Order #', o.OrderNumber,
                N' &bull; PHP ', FORMAT(py.Amount, N'N2'),
                N' &bull; Status: ', py.Status
            ) AS Detail,
            ISNULL(NULLIF(o.CustomerName, N''), N'Store Customer') AS Actor,
            CASE 
                WHEN o.OrderSource IN (N'INSTORE_POS', N'IN_STORE') THEN N'Staff'
                WHEN r.Name = N'Admin' THEN N'Admin'
                WHEN r.Name = N'Staff' THEN N'Staff'
                ELSE N'Customer'
            END AS ActorRole,
            COALESCE(py.PaidAt, py.CreatedAt) AS CreatedAt
        FROM dbo.Payments py
        JOIN dbo.Orders o ON o.Id = py.OrderId
        LEFT JOIN dbo.Users u ON u.Id = o.UserId
        LEFT JOIN dbo.Roles r ON r.Id = u.RoleId
    ) act
    ORDER BY act.CreatedAt DESC
    OFFSET @Offset ROWS
    FETCH NEXT @Limit ROWS ONLY;
END;

GO

-- Stored Procedure (30): sp_AdminReturnReplacements
CREATE OR ALTER PROCEDURE dbo.sp_AdminReturnReplacements @RmaId INT
AS
BEGIN
    SET NOCOUNT ON;
    SELECT v.Id AS variantId, v.SKU AS sku, pc.Color AS color, v.Size AS size,
        i.CurrentStock - i.ReservedStock AS availableStock
    FROM dbo.ReturnRequests rr JOIN dbo.OrderItems oi ON oi.Id = rr.OrderItemId
    JOIN dbo.ProductVariants original ON original.Id = oi.VariantId
    JOIN dbo.ProductColors originalColor ON originalColor.Id = original.ProductColorId
    JOIN dbo.v_VisibleProducts p ON p.Id = originalColor.ProductId
    JOIN dbo.v_VisibleProductColors pc ON pc.ProductId = p.Id
    JOIN dbo.v_VisibleProductVariants v ON v.ProductColorId = pc.Id
    JOIN dbo.v_VisibleInventories i ON i.VariantId = v.Id
    WHERE rr.Id = @RmaId AND rr.RequestType = N'EXCHANGE'
        AND dbo.fn_CalculateEffectivePrice(p.BasePrice, v.PriceAdjustment, p.DiscountPercentage,
            p.DiscountType, p.DiscountAmount, p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive) = oi.UnitPrice
    ORDER BY pc.Color, v.Size;
END;

GO

-- Stored Procedure (31): sp_AdminReviews
CREATE OR ALTER PROCEDURE dbo.sp_AdminReviews @Limit INT = 100
AS
BEGIN
    SET NOCOUNT ON;
    SELECT TOP (@Limit) r.Id, p.Name AS ProductName, r.ProductId, r.ReviewerName, r.Rating,
           r.Title, r.Comment, r.IsVerifiedPurchase, r.IsHidden, r.CreatedAt,
           (SELECT COUNT(*) FROM dbo.ReviewReports rr WHERE rr.ReviewId = r.Id) AS ReportCount
    FROM dbo.ProductReviews r JOIN dbo.v_VisibleProducts p ON p.Id = r.ProductId
    ORDER BY (SELECT COUNT(*) FROM dbo.ReviewReports rr WHERE rr.ReviewId = r.Id) DESC, r.CreatedAt DESC;
END;

GO

-- Stored Procedure (32): sp_AdminSalesByBrandAndCategory
CREATE OR ALTER PROCEDURE dbo.sp_AdminSalesByBrandAndCategory @StartDate DATETIME2, @EndDate DATETIME2
AS
BEGIN
    SET NOCOUNT ON;
    SELECT BrandName AS DimensionName, SUM(UnitsSold) AS UnitsSold, COUNT(DISTINCT OrderId) AS OrderCount,
        CONVERT(DECIMAL(18,2), SUM(Revenue)) AS Revenue,
        ISNULL(CONVERT(DECIMAL(18,2), SUM(Revenue) / NULLIF(SUM(UnitsSold), 0)), 0) AS AverageUnitPrice
    FROM dbo.v_SettledSalesLines WHERE PaidAt >= @StartDate AND PaidAt < @EndDate
    GROUP BY BrandName ORDER BY UnitsSold DESC, Revenue DESC;
    SELECT CategoryName AS DimensionName, SUM(UnitsSold) AS UnitsSold, COUNT(DISTINCT OrderId) AS OrderCount,
        CONVERT(DECIMAL(18,2), SUM(Revenue)) AS Revenue,
        ISNULL(CONVERT(DECIMAL(18,2), SUM(Revenue) / NULLIF(SUM(UnitsSold), 0)), 0) AS AverageUnitPrice
    FROM dbo.v_SettledSalesLines WHERE PaidAt >= @StartDate AND PaidAt < @EndDate
    GROUP BY CategoryName ORDER BY UnitsSold DESC, Revenue DESC;
END;

GO

-- Stored Procedure (33): sp_AdminSalesDaily
CREATE OR ALTER PROCEDURE dbo.sp_AdminSalesDaily @StartDate DATETIME2, @EndDate DATETIME2
AS
BEGIN
    SET NOCOUNT ON;
    SELECT CONVERT(DATE, PaidAt) AS SalesDate, COUNT(*) AS PaymentCount, SUM(Revenue) AS Revenue
    FROM dbo.v_SettledOrderRevenue WHERE PaidAt >= @StartDate AND PaidAt < @EndDate
    GROUP BY CONVERT(DATE, PaidAt) ORDER BY SalesDate;
END;

GO

-- Stored Procedure (34): sp_AdminSalesHourly
CREATE OR ALTER PROCEDURE dbo.sp_AdminSalesHourly @TargetDate DATE
AS
BEGIN
    SET NOCOUNT ON;
    SELECT DATEPART(HOUR, PaidAt) AS SaleHour, COUNT(*) AS OrderCount, SUM(Revenue) AS Revenue
    FROM dbo.v_SettledOrderRevenue WHERE PaidAt >= @TargetDate AND PaidAt < DATEADD(DAY, 1, @TargetDate)
    GROUP BY DATEPART(HOUR, PaidAt) ORDER BY SaleHour;
END;

GO

-- Stored Procedure (35): sp_AdminSalesPerformance
CREATE OR ALTER PROCEDURE dbo.sp_AdminSalesPerformance @StartDate DATETIME2, @EndDate DATETIME2
AS
BEGIN
    SET NOCOUNT ON;
    SELECT ProductId, ProductName, BrandId, BrandName, CategoryId, CategoryName,
        SUM(UnitsSold) AS UnitsSold, COUNT(DISTINCT OrderId) AS OrderCount,
        CONVERT(DECIMAL(18,2), SUM(Revenue)) AS Revenue,
        CONVERT(DECIMAL(18,2), SUM(Revenue) / NULLIF(SUM(UnitsSold), 0)) AS AverageSellingPrice
    FROM dbo.v_SettledSalesLines WHERE PaidAt >= @StartDate AND PaidAt < @EndDate
    GROUP BY ProductId, ProductName, BrandId, BrandName, CategoryId, CategoryName
    ORDER BY UnitsSold DESC, Revenue DESC;
END;

GO

-- Stored Procedure (36): sp_AdminSalesReport
CREATE OR ALTER PROCEDURE dbo.sp_AdminSalesReport @StartDate DATETIME2, @EndDate DATETIME2
AS
BEGIN
    SET NOCOUNT ON;
    SELECT COUNT(*) AS PaymentCount, ISNULL(SUM(Revenue), 0) AS Revenue,
        ISNULL(SUM(CASE WHEN OrderSource = N'ONLINE' THEN Revenue ELSE 0 END), 0) AS OnlineRevenue,
        ISNULL(SUM(CASE WHEN OrderSource = N'INSTORE_POS' THEN Revenue ELSE 0 END), 0) AS InStoreRevenue
    FROM dbo.v_SettledOrderRevenue WHERE PaidAt >= @StartDate AND PaidAt < @EndDate;
END;

GO

-- Stored Procedure (37): sp_AdminSaveBrand
CREATE OR ALTER PROCEDURE dbo.sp_AdminSaveBrand
    @Id INT, @Name NVARCHAR(100), @LogoUrl NVARCHAR(255), @Website NVARCHAR(255), @IsActive BIT
AS
BEGIN
    SET NOCOUNT ON;
    IF NULLIF(LTRIM(RTRIM(@Name)), N'') IS NULL THROW 52105, N'Brand name is required.', 1;
    IF @Id = 0
    BEGIN
        INSERT dbo.Brands (Name, LogoUrl, Website, IsActive) VALUES (@Name, @LogoUrl, @Website, @IsActive);
        SET @Id = CONVERT(INT, SCOPE_IDENTITY());
    END
    ELSE
    BEGIN
        UPDATE dbo.Brands SET Name = @Name, LogoUrl = @LogoUrl, Website = @Website, IsActive = @IsActive WHERE Id = @Id;
        IF @@ROWCOUNT = 0 THROW 52106, N'Brand not found.', 1;
    END;
    SELECT @Id AS Id;
END;

GO

-- Stored Procedure (38): sp_AdminSaveCategory
CREATE OR ALTER PROCEDURE dbo.sp_AdminSaveCategory
    @Id INT, @Name NVARCHAR(100), @Slug NVARCHAR(100), @Description NVARCHAR(500), @DisplayOrder INT, @IsActive BIT
AS
BEGIN
    SET NOCOUNT ON;
    IF NULLIF(LTRIM(RTRIM(@Name)), N'') IS NULL OR NULLIF(LTRIM(RTRIM(@Slug)), N'') IS NULL
        THROW 52103, N'Category name and slug are required.', 1;
    IF @Id = 0
    BEGIN
        INSERT dbo.Categories (Name, Slug, Description, DisplayOrder, IsActive)
        VALUES (@Name, @Slug, @Description, @DisplayOrder, @IsActive);
        SET @Id = CONVERT(INT, SCOPE_IDENTITY());
    END
    ELSE
    BEGIN
        UPDATE dbo.Categories SET Name = @Name, Slug = @Slug, Description = @Description,
            DisplayOrder = @DisplayOrder, IsActive = @IsActive WHERE Id = @Id;
        IF @@ROWCOUNT = 0 THROW 52104, N'Category not found.', 1;
    END;
    SELECT @Id AS Id;
END;

GO

-- Stored Procedure (39): sp_AdminSaveColor
-- 5. Upsert-safe Save Color Procedure
CREATE OR ALTER PROCEDURE dbo.sp_AdminSaveColor
    @Id INT, @ProductId INT, @Color NVARCHAR(50), @ColorType NVARCHAR(20), @SolidHex NCHAR(7),
    @GradientAngle INT, @Stop1 NCHAR(7), @Stop2 NCHAR(7), @Stop3 NCHAR(7), @Stop4 NCHAR(7)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NULLIF(LTRIM(RTRIM(@Color)), N'') IS NULL THROW 52107, N'Color name is required.', 1;
    IF @ColorType NOT IN (N'SOLID', N'LINEAR_GRADIENT') THROW 52108, N'Invalid color type.', 1;
    IF @ColorType = N'SOLID' AND (@SolidHex IS NULL OR @SolidHex NOT LIKE N'#[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]')
        THROW 52109, N'Solid color must use six-digit hex.', 1;
    IF @ColorType = N'LINEAR_GRADIENT' AND (@GradientAngle NOT BETWEEN 0 AND 359 OR @Stop1 IS NULL OR @Stop2 IS NULL)
        THROW 52110, N'Gradient needs angle and at least two stops.', 1;
    IF @ColorType = N'LINEAR_GRADIENT' AND @Stop4 IS NOT NULL AND @Stop3 IS NULL
        THROW 52117, N'Gradient stops must be ordered.', 1;
    IF @ColorType = N'LINEAR_GRADIENT' AND EXISTS
       (SELECT 1 FROM (VALUES (@Stop1), (@Stop2), (@Stop3), (@Stop4)) AS s(Hex)
        WHERE s.Hex IS NOT NULL AND s.Hex NOT LIKE N'#[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]')
        THROW 52111, N'Gradient stops must use six-digit hex.', 1;
    DECLARE @Value NVARCHAR(255) = @SolidHex;
    IF @ColorType = N'LINEAR_GRADIENT'
        SET @Value = CONCAT(N'linear-gradient(', @GradientAngle, N'deg, ', @Stop1, N', ', @Stop2,
                            CASE WHEN @Stop3 IS NULL THEN N'' ELSE CONCAT(N', ', @Stop3) END,
                            CASE WHEN @Stop4 IS NULL THEN N'' ELSE CONCAT(N', ', @Stop4) END, N')');

    -- Auto-resolve existing color by ProductId and Color if @Id = 0
    IF @Id = 0
    BEGIN
        SELECT @Id = Id FROM dbo.ProductColors WHERE ProductId = @ProductId AND Color = @Color;
        IF @Id IS NULL SET @Id = 0;
    END;

    BEGIN TRANSACTION;
    IF @Id = 0
    BEGIN
        INSERT dbo.ProductColors (ProductId, Color, ColorHex, ColorType, GradientAngle)
        VALUES (@ProductId, @Color, @Value, @ColorType, CASE WHEN @ColorType = N'SOLID' THEN NULL ELSE @GradientAngle END);
        SET @Id = CONVERT(INT, SCOPE_IDENTITY());
    END
    ELSE
    BEGIN
        UPDATE dbo.ProductColors SET Color = @Color, ColorHex = @Value, ColorType = @ColorType,
            GradientAngle = CASE WHEN @ColorType = N'SOLID' THEN NULL ELSE @GradientAngle END
        WHERE Id = @Id AND ProductId = @ProductId;
        IF @@ROWCOUNT = 0 THROW 52112, N'Product color not found.', 1;
    END;
    DELETE dbo.ProductColorStops WHERE ProductColorId = @Id;
    IF @ColorType = N'LINEAR_GRADIENT'
        INSERT dbo.ProductColorStops (ProductColorId, StopOrder, ColorHex)
        SELECT @Id, s.StopOrder, s.Hex FROM (VALUES (1, @Stop1), (2, @Stop2), (3, @Stop3), (4, @Stop4)) s(StopOrder, Hex)
        WHERE s.Hex IS NOT NULL;
    COMMIT TRANSACTION;
    SELECT @Id AS Id, @Value AS ColorHex;
END;

GO

-- Stored Procedure (40): sp_AdminSaveGallery
CREATE OR ALTER PROCEDURE dbo.sp_AdminSaveGallery
    @Id INT, @ProductId INT, @ImageUrl NVARCHAR(500), @AltText NVARCHAR(200), @DisplayOrder INT, @IsActive BIT
AS
BEGIN
    SET NOCOUNT ON;
    IF NULLIF(LTRIM(RTRIM(@ImageUrl)), N'') IS NULL OR @DisplayOrder < 1
        THROW 52115, N'Image and positive display order are required.', 1;
    IF @Id = 0
    BEGIN
        INSERT dbo.ProductGalleryImages (ProductId, ImageUrl, AltText, DisplayOrder, IsActive)
        VALUES (@ProductId, @ImageUrl, @AltText, @DisplayOrder, @IsActive);
        SET @Id = CONVERT(INT, SCOPE_IDENTITY());
    END
    ELSE
    BEGIN
        UPDATE dbo.ProductGalleryImages SET ImageUrl = @ImageUrl, AltText = @AltText,
            DisplayOrder = @DisplayOrder, IsActive = @IsActive, UpdatedAt = SYSUTCDATETIME()
        WHERE Id = @Id AND ProductId = @ProductId;
        IF @@ROWCOUNT = 0 THROW 52116, N'Gallery image not found.', 1;
    END;
    SELECT @Id AS Id;
END;

GO

-- Stored Procedure: sp_AdminGetCatalogItemLookups
CREATE OR ALTER PROCEDURE dbo.sp_AdminGetCatalogItemLookups
AS
BEGIN
    SET NOCOUNT ON;

    SELECT Id, BrandId, CategoryId, Name
    FROM dbo.Products
    ORDER BY Name ASC;
END;
GO

-- Stored Procedure: sp_AdminCheckProductDuplicate
CREATE OR ALTER PROCEDURE dbo.sp_AdminCheckProductDuplicate
    @ProductId INT = 0,
    @BrandId INT,
    @CategoryId INT,
    @Name NVARCHAR(200)
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (
        SELECT 1 
        FROM dbo.Products
        WHERE BrandId = @BrandId
          AND CategoryId = @CategoryId
          AND LOWER(LTRIM(RTRIM(Name))) = LOWER(LTRIM(RTRIM(@Name)))
          AND Id <> ISNULL(@ProductId, 0)
    )
    BEGIN
        SELECT CAST(1 AS BIT) AS IsDuplicate;
    END
    ELSE
    BEGIN
        SELECT CAST(0 AS BIT) AS IsDuplicate;
    END
END;
GO

-- Stored Procedure (41): sp_AdminSaveProduct
CREATE OR ALTER PROCEDURE dbo.sp_AdminSaveProduct
    @Id INT,
    @CategoryId INT,
    @BrandId INT,
    @Name NVARCHAR(200),
    @Slug NVARCHAR(220),
    @Description NVARCHAR(MAX) = NULL,
    @RidingStyle NVARCHAR(50) = NULL,
    @BasePrice DECIMAL(18,2),
    @DiscountPercentage INT = 0,
    @DiscountType NVARCHAR(20) = N'PERCENTAGE',
    @DiscountAmount DECIMAL(18,2) = 0.00,
    @DiscountStartDate DATETIME2 = NULL,
    @DiscountEndDate DATETIME2 = NULL,
    @MainImageUrl NVARCHAR(500) = NULL,
    @IsFeatured BIT = 0,
    @IsActive BIT = 1,
    @PublicationStatus NVARCHAR(20) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF NULLIF(LTRIM(RTRIM(@Name)), N'') IS NULL OR NULLIF(LTRIM(RTRIM(@Slug)), N'') IS NULL
       OR @BasePrice < 0 OR @DiscountPercentage NOT BETWEEN 0 AND 100
        THROW 52101, N'Invalid product details.', 1;

    -- Enforce duplicate validation: same brand, category, and name cannot be duplicated
    IF EXISTS (
        SELECT 1 
        FROM dbo.Products
        WHERE BrandId = @BrandId
          AND CategoryId = @CategoryId
          AND LOWER(LTRIM(RTRIM(Name))) = LOWER(LTRIM(RTRIM(@Name)))
          AND Id <> @Id
    )
    BEGIN
        THROW 52102, N'A helmet model with this brand, category, and name already exists in the catalog.', 1;
    END;

    -- Resolve PublicationStatus: if omitted, derive from IsActive
    IF @PublicationStatus IS NULL OR @PublicationStatus NOT IN (N'Draft', N'Published', N'Archived')
    BEGIN
        SET @PublicationStatus = CASE WHEN @IsActive = 1 THEN N'Published' ELSE N'Draft' END;
    END;

    DECLARE @UniqueSlug NVARCHAR(220) = @Slug;
    DECLARE @SlugCounter INT = 1;
    WHILE EXISTS (SELECT 1 FROM dbo.Products WHERE Slug = @UniqueSlug AND Id <> @Id)
    BEGIN
        SET @SlugCounter = @SlugCounter + 1;
        SET @UniqueSlug = SUBSTRING(@Slug, 1, 200) + N'-' + CAST(@SlugCounter AS NVARCHAR(10));
    END;
    SET @Slug = @UniqueSlug;

    IF @Id = 0
    BEGIN
        INSERT INTO dbo.Products (
            CategoryId, BrandId, Name, Slug, Description, BasePrice,
            DiscountPercentage, DiscountType, DiscountAmount, DiscountStartDate, DiscountEndDate, DiscountIsActive,
            MainImageUrl, IsActive, PublicationStatus, CreatedAt, UpdatedAt
        )
        VALUES (
            @CategoryId, @BrandId, @Name, @Slug, @Description, @BasePrice,
            @DiscountPercentage, @DiscountType, @DiscountAmount, @DiscountStartDate, @DiscountEndDate,
            CASE WHEN (@DiscountPercentage > 0 OR @DiscountAmount > 0) THEN 1 ELSE 0 END,
            NULLIF(LTRIM(RTRIM(@MainImageUrl)), N''), @IsActive, @PublicationStatus,
            SYSUTCDATETIME(), SYSUTCDATETIME()
        );

        SET @Id = SCOPE_IDENTITY();
    END
    ELSE
    BEGIN
        UPDATE dbo.Products
        SET CategoryId = @CategoryId,
            BrandId = @BrandId,
            Name = @Name,
            Slug = @Slug,
            Description = @Description,
            BasePrice = @BasePrice,
            DiscountPercentage = @DiscountPercentage,
            DiscountType = @DiscountType,
            DiscountAmount = @DiscountAmount,
            DiscountStartDate = @DiscountStartDate,
            DiscountEndDate = @DiscountEndDate,
            DiscountIsActive = CASE WHEN (@DiscountPercentage > 0 OR @DiscountAmount > 0) THEN 1 ELSE 0 END,
            MainImageUrl = NULLIF(LTRIM(RTRIM(@MainImageUrl)), N''),
            IsActive = @IsActive,
            PublicationStatus = @PublicationStatus,
            UpdatedAt = SYSUTCDATETIME()
        WHERE Id = @Id;
    END;

    SELECT 
        p.Id, p.CategoryId, p.BrandId, p.Name, p.Slug, p.Description, p.BasePrice,
        p.DiscountPercentage, p.DiscountType, p.DiscountAmount, p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive,
        p.MainImageUrl, p.IsActive, p.PublicationStatus,
        c.Name AS CategoryName, b.Name AS BrandName,
        dbo.fn_CalculateEffectivePrice(p.BasePrice, 0, p.DiscountPercentage, p.DiscountType, p.DiscountAmount, p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive) AS EffectivePrice
    FROM dbo.Products p
    LEFT JOIN dbo.Categories c ON c.Id = p.CategoryId
    LEFT JOIN dbo.Brands b ON b.Id = p.BrandId
    WHERE p.Id = @Id;
END;

GO

-- Stored Procedure (42): sp_AdminSaveProductSpecifications
CREATE OR ALTER PROCEDURE dbo.sp_AdminSaveProductSpecifications
    @ProductId INT,
    @SpecsJson NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Products WHERE Id = @ProductId)
        THROW 52120, N'Product not found.', 1;

    DECLARE @CategoryId INT;
    SELECT @CategoryId = CategoryId FROM dbo.Products WHERE Id = @ProductId;

    -- If null, empty string, or empty array, remove all specifications for this product
    IF @SpecsJson IS NULL OR LTRIM(RTRIM(@SpecsJson)) = N'' OR @SpecsJson = N'[]'
    BEGIN
        DELETE FROM dbo.ProductSpecificationValues WHERE ProductId = @ProductId;
        RETURN;
    END;

    BEGIN TRANSACTION;

    DECLARE @ParsedSpecs TABLE (
        SpecKey NVARCHAR(80),
        DisplayName NVARCHAR(120),
        SpecValue NVARCHAR(1000),
        DisplayOrder INT IDENTITY(1,1)
    );

    INSERT INTO @ParsedSpecs (SpecKey, DisplayName, SpecValue)
    SELECT 
        LOWER(LTRIM(RTRIM(COALESCE(JSON_VALUE(s.value, '$.key'), JSON_VALUE(s.value, '$.SpecificationKey'), JSON_VALUE(s.value, '$.specificationKey'))))),
        LTRIM(RTRIM(COALESCE(JSON_VALUE(s.value, '$.name'), JSON_VALUE(s.value, '$.DisplayName'), JSON_VALUE(s.value, '$.displayName'), JSON_VALUE(s.value, '$.key'), JSON_VALUE(s.value, '$.SpecificationKey')))),
        LTRIM(RTRIM(COALESCE(JSON_VALUE(s.value, '$.value'), JSON_VALUE(s.value, '$.SpecificationValue'), JSON_VALUE(s.value, '$.specificationValue'))))
    FROM OPENJSON(@SpecsJson) AS s
    WHERE NULLIF(LTRIM(RTRIM(COALESCE(JSON_VALUE(s.value, '$.key'), JSON_VALUE(s.value, '$.SpecificationKey'), JSON_VALUE(s.value, '$.specificationKey')))), N'') IS NOT NULL
      AND NULLIF(LTRIM(RTRIM(COALESCE(JSON_VALUE(s.value, '$.value'), JSON_VALUE(s.value, '$.SpecificationValue'), JSON_VALUE(s.value, '$.specificationValue')))), N'') IS NOT NULL;

    -- Ensure definition entries exist (deduplicated by SpecKey)
    INSERT INTO dbo.SpecificationDefinitions (SpecificationKey, DisplayName, IsActive, CreatedAt)
    SELECT p.SpecKey, MAX(ISNULL(NULLIF(p.DisplayName, N''), p.SpecKey)), 1, SYSUTCDATETIME()
    FROM @ParsedSpecs p
    WHERE NOT EXISTS (
        SELECT 1 FROM dbo.SpecificationDefinitions d
        WHERE d.SpecificationKey = p.SpecKey
    )
    GROUP BY p.SpecKey;

    -- Ensure category mapping exists
    IF @CategoryId IS NOT NULL
    BEGIN
        INSERT INTO dbo.CategorySpecifications (CategoryId, SpecificationId, DisplayOrder, IsRequired)
        SELECT @CategoryId, d.Id, MIN(p.DisplayOrder), 0
        FROM @ParsedSpecs p
        INNER JOIN dbo.SpecificationDefinitions d ON d.SpecificationKey = p.SpecKey
        WHERE NOT EXISTS (
            SELECT 1 FROM dbo.CategorySpecifications cs
            WHERE cs.CategoryId = @CategoryId AND cs.SpecificationId = d.Id
        )
        GROUP BY d.Id;
    END;

    -- Upsert ProductSpecificationValues and purge removed specifications
    MERGE dbo.ProductSpecificationValues AS target
    USING (
        SELECT d.Id AS SpecificationId, MAX(p.SpecValue) AS SpecValue
        FROM @ParsedSpecs p
        INNER JOIN dbo.SpecificationDefinitions d ON d.SpecificationKey = p.SpecKey
        GROUP BY d.Id
    ) AS source
    ON (target.ProductId = @ProductId AND target.SpecificationId = source.SpecificationId)
    WHEN MATCHED THEN
        UPDATE SET target.SpecificationValue = source.SpecValue,
                   target.UpdatedAt = SYSUTCDATETIME()
    WHEN NOT MATCHED THEN
        INSERT (ProductId, SpecificationId, SpecificationValue, CreatedAt)
        VALUES (@ProductId, source.SpecificationId, source.SpecValue, SYSUTCDATETIME())
    WHEN NOT MATCHED BY SOURCE AND target.ProductId = @ProductId THEN
        DELETE;

    COMMIT TRANSACTION;
END;

GO

-- Stored Procedure (43): sp_AdminSaveVariant
CREATE OR ALTER PROCEDURE dbo.sp_AdminSaveVariant @Id INT, @ProductColorId INT, @SKU NVARCHAR(100), @Size NVARCHAR(20), @PriceAdjustment DECIMAL(18,2), @ReorderPoint INT, @IsActive BIT = 1 AS BEGIN SET NOCOUNT ON; SET XACT_ABORT ON; IF @IsActive IS NULL SET @IsActive = 1; IF NULLIF(LTRIM(RTRIM(@SKU)), N'') IS NULL OR NULLIF(LTRIM(RTRIM(@Size)), N'') IS NULL OR @ReorderPoint < 0 THROW 52113, N'Invalid variant details.', 1; IF @Id = 0 BEGIN SELECT @Id = Id FROM dbo.ProductVariants WHERE ProductColorId = @ProductColorId AND Size = @Size; IF @Id IS NULL OR @Id = 0 SELECT @Id = Id FROM dbo.ProductVariants WHERE SKU = @SKU; IF @Id IS NULL SET @Id = 0; END; BEGIN TRANSACTION; IF @Id = 0 BEGIN INSERT dbo.ProductVariants (ProductColorId, SKU, Size, PriceAdjustment, IsActive) VALUES (@ProductColorId, @SKU, @Size, @PriceAdjustment, @IsActive); SET @Id = CONVERT(INT, SCOPE_IDENTITY()); INSERT dbo.Inventories (VariantId, CurrentStock, ReorderPoint) VALUES (@Id, 0, @ReorderPoint); END ELSE BEGIN IF EXISTS (SELECT 1 FROM dbo.OrderItems oi JOIN dbo.ProductVariants v WITH (UPDLOCK, ROWLOCK) ON v.Id = oi.VariantId WHERE oi.VariantId = @Id AND (v.ProductColorId <> @ProductColorId OR v.SKU <> @SKU OR v.Size <> @Size)) THROW 52118, N'Cannot change color, SKU, or size of a variant linked to an order.', 1; UPDATE dbo.ProductVariants SET ProductColorId = @ProductColorId, SKU = @SKU, Size = @Size, PriceAdjustment = @PriceAdjustment, IsActive = @IsActive WHERE Id = @Id; IF @@ROWCOUNT = 0 THROW 52114, N'Variant not found.', 1; UPDATE dbo.Inventories SET ReorderPoint = @ReorderPoint, UpdatedAt = SYSUTCDATETIME() WHERE VariantId = @Id; END; COMMIT TRANSACTION; SELECT @Id AS Id; END;

GO

-- Stored Procedure (44): sp_AdminSaveVoucher
-- 2. Procedure: dbo.sp_AdminSaveVoucher
CREATE OR ALTER PROCEDURE dbo.sp_AdminSaveVoucher
    @Id INT = 0, 
    @Code NVARCHAR(30), 
    @DiscountType NVARCHAR(20),
    @DiscountValue DECIMAL(18,2), 
    @MinimumSpend DECIMAL(18,2) = 0,
    @ExpiresAt DATETIME2 = NULL, 
    @UsageLimit INT = NULL, 
    @IsActive BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET @Code = UPPER(LTRIM(RTRIM(@Code)));

    IF @Code IS NULL OR LEN(@Code) NOT BETWEEN 3 AND 30 OR
       @Code COLLATE Latin1_General_100_BIN2 LIKE N'%[^A-Z0-9-]%'
        THROW 54001, N'Use 3-30 letters, numbers or hyphens for the voucher code.', 1;

    IF @DiscountType IS NULL OR @DiscountType NOT IN (N'PERCENTAGE', N'FIXED_AMOUNT', N'FREE_SHIPPING') OR
       @DiscountValue IS NULL OR
       (@DiscountType <> N'FREE_SHIPPING' AND @DiscountValue <= 0) OR
       (@DiscountType = N'FREE_SHIPPING' AND @DiscountValue < 0) OR
       (@DiscountType = N'PERCENTAGE' AND @DiscountValue > 100) OR
       @MinimumSpend IS NULL OR @MinimumSpend < 0 OR @UsageLimit <= 0
        THROW 54002, N'Check the discount, minimum spend and usage limit.', 1;

    -- Past dates are allowed only when retaining an existing expiry
    IF @ExpiresAt <= SYSUTCDATETIME() AND NOT EXISTS
        (SELECT 1 FROM dbo.Vouchers WHERE Id = @Id AND ExpiresAt = @ExpiresAt)
        THROW 54003, N'Choose a future expiry date.', 1;

    BEGIN TRANSACTION;
    IF @Id <> 0 AND NOT EXISTS (SELECT 1 FROM dbo.Vouchers WITH (UPDLOCK, ROWLOCK) WHERE Id = @Id)
        THROW 54004, N'Voucher not found.', 1;

    IF EXISTS (SELECT 1 FROM dbo.Vouchers WHERE Code = @Code AND Id <> @Id)
        THROW 54005, N'This voucher code already exists.', 1;

    IF EXISTS (SELECT 1 FROM dbo.VoucherRedemptions WHERE VoucherId = @Id) AND
       EXISTS (SELECT 1 FROM dbo.Vouchers WHERE Id = @Id AND Code <> @Code)
        THROW 54006, N'A redeemed voucher code cannot be renamed.', 1;

    IF @UsageLimit < (SELECT COUNT(*) FROM dbo.VoucherRedemptions WHERE VoucherId = @Id AND ReleasedAt IS NULL)
        THROW 54007, N'Usage limit cannot be lower than current usage.', 1;

    IF @Id = 0
    BEGIN
        INSERT dbo.Vouchers(Code, DiscountType, DiscountValue, MinimumSpend, ExpiresAt, UsageLimit, IsActive)
        VALUES (@Code, @DiscountType, @DiscountValue, @MinimumSpend, @ExpiresAt, @UsageLimit, @IsActive);
        SET @Id = CONVERT(INT, SCOPE_IDENTITY());
    END
    ELSE
    BEGIN
        UPDATE dbo.Vouchers 
        SET Code = @Code, 
            DiscountType = @DiscountType, 
            DiscountValue = @DiscountValue,
            MinimumSpend = @MinimumSpend, 
            ExpiresAt = @ExpiresAt, 
            UsageLimit = @UsageLimit,
            IsActive = @IsActive, 
            UpdatedAt = SYSUTCDATETIME() 
        WHERE Id = @Id;
    END

    COMMIT TRANSACTION;
    SELECT @Id AS Id;
END;

GO

-- Stored Procedure (45): sp_AdminSellableVariants
CREATE OR ALTER PROCEDURE dbo.sp_AdminSellableVariants
    @Search NVARCHAR(200) = NULL,
    @Brand NVARCHAR(100) = NULL,
    @Category NVARCHAR(100) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @Search = NULLIF(LTRIM(RTRIM(@Search)), N'');
    SET @Brand = NULLIF(LTRIM(RTRIM(@Brand)), N'');
    SET @Category = NULLIF(LTRIM(RTRIM(@Category)), N'');
    SELECT v.Id AS VariantId, p.Id AS ProductId, v.SKU,
           p.Name AS ProductName, b.Name AS Brand, cat.Name AS Category,
           p.MainImageUrl, c.Color, c.ColorHex, v.Size,
           i.CurrentStock - i.ReservedStock AS AvailableStock,
           dbo.fn_CalculateEffectivePrice(p.BasePrice, v.PriceAdjustment,
               p.DiscountPercentage, p.DiscountType, p.DiscountAmount,
               p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive) AS UnitPrice,
           CASE WHEN i.CurrentStock - i.ReservedStock <= 0 THEN N'out_of_stock'
                WHEN i.CurrentStock - i.ReservedStock <= i.ReorderPoint THEN N'low_stock'
                ELSE N'in_stock' END AS StockStatus
    FROM dbo.v_VisibleProductVariants v
    JOIN dbo.v_VisibleProductColors c ON c.Id = v.ProductColorId
    JOIN dbo.v_VisibleProducts p ON p.Id = c.ProductId
    JOIN dbo.Brands b ON b.Id = p.BrandId
    JOIN dbo.Categories cat ON cat.Id = p.CategoryId
    JOIN dbo.v_VisibleInventories i ON i.VariantId = v.Id
    WHERE p.IsActive = 1 AND v.IsActive = 1
      AND (@Search IS NULL OR p.Name LIKE N'%' + @Search + N'%'
           OR b.Name LIKE N'%' + @Search + N'%'
           OR v.SKU LIKE N'%' + @Search + N'%'
           OR c.Color LIKE N'%' + @Search + N'%'
           OR CONCAT(b.Name, N' ', p.Name) LIKE N'%' + @Search + N'%')
      AND (@Brand IS NULL OR b.Name = @Brand)
      AND (@Category IS NULL OR cat.Name = @Category)
    ORDER BY b.Name, p.Name, c.Color, v.Size;
END;

GO

-- Stored Procedure (46): sp_AdminSpecifications
CREATE OR ALTER PROCEDURE dbo.sp_AdminSpecifications @ProductId INT
AS
BEGIN
    SET NOCOUNT ON;
    SELECT d.SpecificationKey, d.DisplayName, cs.DisplayOrder, cs.IsRequired,
           v.SpecificationValue
    FROM dbo.Products p JOIN dbo.CategorySpecifications cs ON cs.CategoryId = p.CategoryId
    JOIN dbo.SpecificationDefinitions d ON d.Id = cs.SpecificationId AND d.IsActive = 1
    LEFT JOIN dbo.ProductSpecificationValues v ON v.ProductId = p.Id AND v.SpecificationId = d.Id
    WHERE p.Id = @ProductId ORDER BY cs.DisplayOrder, d.DisplayName;
END;

GO

-- Stored Procedure (47): sp_AdminStockAuditLogs
CREATE OR ALTER PROCEDURE dbo.sp_AdminStockAuditLogs
    @VariantId INT = NULL,
    @Search NVARCHAR(200) = NULL,
    @Limit INT = 100
AS
BEGIN
    SET NOCOUNT ON;
    SET @Search = NULLIF(LTRIM(RTRIM(@Search)), N'');

    SELECT TOP (@Limit)
        l.Id,
        l.VariantId,
        b.Name AS BrandName,
        p.Id AS ProductId,
        p.Name AS ProductName,
        c.Color,
        v.Size,
        v.SKU,
        l.ChangeType,
        l.PreviousStock,
        l.QuantityChanged,
        l.NewStock,
        l.ReferenceNumber,
        l.Notes,
        l.CreatedAt,
        ISNULL(NULLIF(LTRIM(RTRIM(CONCAT(u.FirstName, N' ', u.LastName))), N''), N'Staff Admin') AS PerformedBy
    FROM dbo.v_VisibleStockAuditLogs l
    JOIN dbo.v_VisibleProductVariants v ON v.Id = l.VariantId
    JOIN dbo.v_VisibleProductColors c ON c.Id = v.ProductColorId
    JOIN dbo.v_VisibleProducts p ON p.Id = c.ProductId
    JOIN dbo.Brands b ON b.Id = p.BrandId
    LEFT JOIN dbo.Users u ON u.Id = l.UserId
    WHERE (@VariantId IS NULL OR l.VariantId = @VariantId)
      AND (
          @Search IS NULL
          OR b.Name LIKE N'%' + @Search + N'%'
          OR p.Name LIKE N'%' + @Search + N'%'
          OR v.SKU LIKE N'%' + @Search + N'%'
          OR c.Color LIKE N'%' + @Search + N'%'
          OR l.ReferenceNumber LIKE N'%' + @Search + N'%'
      )
    ORDER BY l.CreatedAt DESC, l.Id DESC;
END;

GO

-- Stored Procedure (48): sp_AdminStockHistory
CREATE OR ALTER PROCEDURE dbo.sp_AdminStockHistory @VariantId INT, @Limit INT = 50
AS
BEGIN
    SET NOCOUNT ON;
    SELECT TOP (@Limit) l.Id, l.VariantId, l.ChangeType, l.PreviousStock, l.QuantityChanged,
           l.NewStock, l.ReferenceNumber, l.Notes, l.CreatedAt,
           CONCAT(u.FirstName, N' ', u.LastName) AS PerformedBy
    FROM dbo.v_VisibleStockAuditLogs l LEFT JOIN dbo.Users u ON u.Id = l.UserId
    WHERE l.VariantId = @VariantId ORDER BY l.CreatedAt DESC, l.Id DESC;
END;

GO

-- Stored Procedure (49): sp_AdminToggleReviewVisibility
CREATE OR ALTER PROCEDURE dbo.sp_AdminToggleReviewVisibility
    @ReviewId INT,
    @NewIsHidden BIT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        BEGIN TRANSACTION;

        IF NOT EXISTS (SELECT 1 FROM dbo.ProductReviews WITH (UPDLOCK, ROWLOCK) WHERE Id = @ReviewId)
            THROW 51020, N'Review not found.', 1;

        UPDATE dbo.ProductReviews WITH (UPDLOCK, ROWLOCK)
        SET IsHidden = CASE WHEN IsHidden = 1 THEN 0 ELSE 1 END
        WHERE Id = @ReviewId;

        SELECT @NewIsHidden = IsHidden
        FROM dbo.ProductReviews
        WHERE Id = @ReviewId;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;

GO

-- Stored Procedure (50): sp_AdminToggleVariantActive
-- ----------------------------------------------------------------------------
-- 2. Procedure: dbo.sp_AdminToggleVariantActive
-- ----------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_AdminToggleVariantActive
    @VariantId INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @VariantId IS NULL OR @VariantId <= 0
    BEGIN
        THROW 52120, N'Invalid variant ID.', 1;
    END;

    BEGIN TRANSACTION;

    DECLARE @NewStatus BIT;

    UPDATE dbo.ProductVariants WITH (UPDLOCK, ROWLOCK)
    SET IsActive = CASE WHEN IsActive = 1 THEN 0 ELSE 1 END
    WHERE Id = @VariantId;

    IF @@ROWCOUNT = 0
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 52119, N'Variant not found.', 1;
    END;

    SELECT @NewStatus = IsActive
    FROM dbo.ProductVariants
    WHERE Id = @VariantId;

    COMMIT TRANSACTION;

    SELECT @VariantId AS VariantId, @NewStatus AS IsActive;
END;

GO

-- Stored Procedure (51): sp_AdminUpdateOrderStatus
CREATE OR ALTER PROCEDURE dbo.sp_AdminUpdateOrderStatus
    @OrderId INT, @NewStatus NVARCHAR(50), @Notes NVARCHAR(500) = NULL,
    @Courier NVARCHAR(100) = NULL, @TrackingNumber NVARCHAR(100) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @OldStatus NVARCHAR(50), @Method NVARCHAR(50), @Number NVARCHAR(50), @UserId INT, @Committed BIT;
        SELECT @OldStatus = Status, @Method = ShippingMethod, @Number = OrderNumber, @UserId = UserId
        FROM dbo.Orders WITH (UPDLOCK, ROWLOCK) WHERE Id = @OrderId;
        IF @OldStatus IS NULL THROW 52001, N'Order not found.', 1;
        IF NOT (
            (@OldStatus = N'Processing' AND @NewStatus = N'ReadyForPickup' AND @Method = N'Pickup') OR
            (@OldStatus = N'Processing' AND @NewStatus = N'Shipped' AND @Method = N'Delivery') OR
            (@OldStatus = N'ReadyForPickup' AND @NewStatus = N'Completed' AND @Method = N'Pickup') OR
            (@OldStatus = N'Shipped' AND @NewStatus IN (N'Delivered', N'Completed') AND @Method = N'Delivery') OR
            (@OldStatus = N'Delivered' AND @NewStatus = N'Completed' AND @Method = N'Delivery') OR
            (@OldStatus IN (N'PendingPayment', N'Processing') AND @NewStatus = N'Cancelled'))
            THROW 52002, N'Invalid transition for this fulfillment method.', 1;
        IF @NewStatus = N'Shipped' AND (NULLIF(LTRIM(RTRIM(@Courier)), N'') IS NULL OR NULLIF(LTRIM(RTRIM(@TrackingNumber)), N'') IS NULL)
            THROW 55006, N'Courier and tracking number are required.', 1;
        IF @NewStatus <> N'Cancelled' AND NOT EXISTS (
            SELECT 1 FROM dbo.Payments WHERE OrderId = @OrderId AND
            (Status = N'Completed' OR (Status = N'Pending' AND PaymentGateway IN (N'Cash', N'CashOnDelivery'))))
            THROW 52003, N'Order requires a valid payment record.', 1;
        SET @Committed = CASE WHEN EXISTS (SELECT 1 FROM dbo.StockAuditLogs WHERE ReferenceNumber = @Number AND ChangeType = N'ONLINE_SALE' AND QuantityChanged < 0) THEN 1 ELSE 0 END;
        IF @NewStatus IN (N'Shipped', N'Completed') AND @Committed = 0
            EXEC dbo.sp_ChangeOrderInventory @OrderId, N'COMMIT', @UserId;
        IF @NewStatus = N'Cancelled'
        BEGIN
            IF @Committed = 1 EXEC dbo.sp_ChangeOrderInventory @OrderId, N'RESTORE', @UserId;
            ELSE EXEC dbo.sp_ChangeOrderInventory @OrderId, N'RELEASE', @UserId;
            UPDATE dbo.Payments SET Status = N'Cancelled' WHERE OrderId = @OrderId AND Status IN (N'Pending', N'Failed');
            IF EXISTS (SELECT 1 FROM dbo.Payments WHERE OrderId = @OrderId AND Status = N'Completed')
                SET @Notes = LEFT(CONCAT(@Notes, N' | Refund pending manual confirmation.'), 500);
        END;
        IF @NewStatus IN (N'Completed', N'Delivered')
            UPDATE dbo.Payments SET Status = N'Completed', PaidAt = SYSUTCDATETIME()
            WHERE OrderId = @OrderId AND Status = N'Pending' AND PaymentGateway IN (N'Cash', N'CashOnDelivery');
        UPDATE dbo.Orders SET Status = @NewStatus, Notes = COALESCE(@Notes, Notes),
            Courier = COALESCE(@Courier, Courier), TrackingNumber = COALESCE(@TrackingNumber, TrackingNumber), UpdatedAt = SYSUTCDATETIME()
        WHERE Id = @OrderId;
        EXEC dbo.sp_RefreshOrderStockAlerts @OrderId;
        COMMIT TRANSACTION;
        SELECT @OrderId AS Id, @NewStatus AS Status, @Courier AS Courier, @TrackingNumber AS TrackingNumber;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;

GO

-- Stored Procedure (52): sp_AdminUpdateUser
CREATE OR ALTER PROCEDURE dbo.sp_AdminUpdateUser
    @UserId INT,
    @FirstName NVARCHAR(100),
    @LastName NVARCHAR(100),
    @PhoneNumber NVARCHAR(30),
    @RoleName NVARCHAR(50),
    @IsActive BIT,
    @ActorUserId INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF NULLIF(LTRIM(RTRIM(@FirstName)), N'') IS NULL OR NULLIF(LTRIM(RTRIM(@LastName)), N'') IS NULL
        THROW 52008, N'First and last name are required.', 1;

    IF NULLIF(LTRIM(RTRIM(@PhoneNumber)), N'') IS NULL
        THROW 52012, N'Phone number is required.', 1;

    BEGIN TRANSACTION;

    DECLARE @RoleId INT, @OldRole NVARCHAR(50), @OldActive BIT;
    SELECT @RoleId = Id FROM dbo.Roles WHERE Name = @RoleName;
    SELECT @OldRole = r.Name, @OldActive = u.IsActive
    FROM dbo.Users u WITH (UPDLOCK, ROWLOCK) JOIN dbo.Roles r ON r.Id = u.RoleId WHERE u.Id = @UserId;

    IF @RoleId IS NULL OR @OldRole IS NULL THROW 52009, N'User or role not found.', 1;

    IF @UserId = @ActorUserId AND (@RoleName <> N'Admin' OR @IsActive = 0)
        THROW 52010, N'You cannot remove your own admin access.', 1;

    IF @OldRole = N'Admin' AND @OldActive = 1 AND (@RoleName <> N'Admin' OR @IsActive = 0)
       AND (SELECT COUNT(*) FROM dbo.Users u JOIN dbo.Roles r ON r.Id = u.RoleId WHERE r.Name = N'Admin' AND u.IsActive = 1) <= 1
        THROW 52011, N'At least one active admin is required.', 1;

    IF EXISTS (SELECT 1 FROM dbo.Users WHERE PhoneNumber = LTRIM(RTRIM(@PhoneNumber)) AND Id <> @UserId)
        THROW 52013, N'This phone number is already registered to another account.', 1;

    UPDATE dbo.Users 
    SET FirstName = LTRIM(RTRIM(@FirstName)), 
        LastName = LTRIM(RTRIM(@LastName)),
        PhoneNumber = LTRIM(RTRIM(@PhoneNumber)), 
        RoleId = @RoleId, 
        IsActive = @IsActive, 
        UpdatedAt = SYSUTCDATETIME()
    WHERE Id = @UserId;

    COMMIT TRANSACTION;

    SELECT @UserId AS Id;
END;

GO

-- Stored Procedure (53): sp_AdminUpdateUserRole
CREATE OR ALTER PROCEDURE dbo.sp_AdminUpdateUserRole
    @UserId INT,
    @RoleName NVARCHAR(50),
    @ActorUserId INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRANSACTION;

    DECLARE @RoleId INT, @OldRole NVARCHAR(50), @OldActive BIT;
    SELECT @RoleId = Id FROM dbo.Roles WHERE Name = @RoleName;
    SELECT @OldRole = r.Name, @OldActive = u.IsActive
    FROM dbo.Users u WITH (UPDLOCK, ROWLOCK) 
    JOIN dbo.Roles r ON r.Id = u.RoleId 
    WHERE u.Id = @UserId;

    IF @RoleId IS NULL OR @OldRole IS NULL 
        THROW 52009, N'User or target role not found.', 1;

    -- Prevent self-demotion from Admin
    IF @UserId = @ActorUserId AND @RoleName <> N'Admin'
        THROW 52010, N'You cannot remove your own admin access.', 1;

    -- Guard against removing the last active Admin
    IF @OldRole = N'Admin' AND @OldActive = 1 AND @RoleName <> N'Admin'
       AND (SELECT COUNT(*) FROM dbo.Users u JOIN dbo.Roles r ON r.Id = u.RoleId WHERE r.Name = N'Admin' AND u.IsActive = 1) <= 1
        THROW 52011, N'At least one active admin is required in the system.', 1;

    UPDATE dbo.Users 
    SET RoleId = @RoleId, 
        UpdatedAt = SYSUTCDATETIME()
    WHERE Id = @UserId;

    COMMIT TRANSACTION;

    SELECT @UserId AS Id, @RoleName AS NewRole;
END;

GO

-- Stored Procedure (54): sp_AdminUsers
CREATE OR ALTER PROCEDURE dbo.sp_AdminUsers @Limit INT = 200
AS
BEGIN
    SET NOCOUNT ON;
    SELECT TOP (@Limit) u.Id, u.FirstName, u.LastName, u.Email, u.PhoneNumber,
           r.Name AS Role, u.IsActive, u.CreatedAt
    FROM dbo.Users u JOIN dbo.Roles r ON r.Id = u.RoleId
    ORDER BY u.CreatedAt DESC, u.Id DESC;
END;

GO

-- Stored Procedure (55): sp_AdminVariants
-- 3. Retrieve product variants for admin API
CREATE OR ALTER PROCEDURE dbo.sp_AdminVariants
    @ProductId INT
AS
BEGIN
    SET NOCOUNT ON;
    SELECT v.Id, v.ProductColorId, c.Color, v.SKU, v.Size, v.PriceAdjustment, v.IsActive,
           ISNULL(i.CurrentStock, 0) AS CurrentStock,
           ISNULL(i.ReservedStock, 0) AS ReservedStock,
           ISNULL(i.ReorderPoint, 3) AS ReorderPoint
    FROM dbo.ProductVariants v
    JOIN dbo.ProductColors c ON c.Id = v.ProductColorId
    LEFT JOIN dbo.Inventories i ON i.VariantId = v.Id
    WHERE c.ProductId = @ProductId
    ORDER BY c.Color, v.Size;
END;

GO

-- Stored Procedure (56): sp_AdminVouchers
CREATE OR ALTER PROCEDURE dbo.sp_AdminVouchers
AS
BEGIN
    SET NOCOUNT ON;
    SELECT v.*, (SELECT COUNT(*) FROM dbo.VoucherRedemptions r
        WHERE r.VoucherId = v.Id AND r.ReleasedAt IS NULL) AS UsageCount,
        CAST(CASE WHEN EXISTS (SELECT 1 FROM dbo.VoucherRedemptions r WHERE r.VoucherId = v.Id)
            THEN 1 ELSE 0 END AS BIT) AS HasRedemptions
    FROM dbo.Vouchers v ORDER BY v.CreatedAt DESC, v.Id DESC;
END;

GO

-- Stored Procedure (57): sp_AdminWebhookEvents
CREATE OR ALTER PROCEDURE dbo.sp_AdminWebhookEvents @Limit INT = 100
AS
BEGIN
    SET NOCOUNT ON;
    SELECT TOP (@Limit) Id, HitPayPaymentId, ReferenceNumber, IsSignatureValid,
           ProcessingStatus, ErrorMessage, CreatedAt
    FROM dbo.HitPayWebhookLogs ORDER BY CreatedAt DESC, Id DESC;
END;

GO

-- Stored Procedure (58): sp_ApplyOrderVoucher
-- 3. UPDATE STORED PROCEDURE: sp_ApplyOrderVoucher (Enforce One-Time Use Per Customer)
CREATE OR ALTER PROCEDURE dbo.sp_ApplyOrderVoucher
    @OrderId INT, 
    @Code NVARCHAR(30)
AS
BEGIN
    SET NOCOUNT ON;
    IF @@TRANCOUNT = 0 THROW 54008, N'Voucher redemption requires an order transaction.', 1;

    DECLARE @Subtotal DECIMAL(18,2), @Id INT, @Discount DECIMAL(18,2), @Type NVARCHAR(20);
    DECLARE @CustomerId INT, @CustomerEmail NVARCHAR(255);

    SELECT 
        @CustomerId = UserId, 
        @CustomerEmail = LTRIM(RTRIM(CustomerEmail))
    FROM dbo.Orders WITH (UPDLOCK, ROWLOCK)
    WHERE Id = @OrderId AND OrderSource = N'ONLINE' AND Status IN (N'PendingPayment', N'Processing');

    IF @@ROWCOUNT = 0
        THROW 54015, N'This order cannot accept a voucher.', 1;

    IF EXISTS (SELECT 1 FROM dbo.VoucherRedemptions WHERE OrderId = @OrderId)
        THROW 54016, N'This order already has a voucher.', 1;

    SELECT @Subtotal = SUM(TotalPrice) FROM dbo.OrderItems WHERE OrderId = @OrderId;

    EXEC dbo.sp_CalculateVoucher @Code, @Subtotal, 1, @Id OUTPUT, @Discount OUTPUT, @Type OUTPUT;

    -- Strict One-Time Use Per Customer Check
    IF EXISTS (
        SELECT 1 
        FROM dbo.VoucherRedemptions vr
        JOIN dbo.Orders o ON vr.OrderId = o.Id
        WHERE vr.VoucherId = @Id 
          AND vr.OrderId <> @OrderId
          AND vr.ReleasedAt IS NULL
          AND o.Status <> N'Cancelled'
          AND (
              (@CustomerId IS NOT NULL AND o.UserId = @CustomerId)
              OR (@CustomerEmail IS NOT NULL AND LEN(@CustomerEmail) > 0 
                  AND LOWER(LTRIM(RTRIM(o.CustomerEmail))) = LOWER(@CustomerEmail))
          )
    )
    BEGIN
        THROW 54017, N'You have already used this voucher code. Vouchers are limited to one use per customer.', 1;
    END

    IF @Type = N'FREE_SHIPPING'
    BEGIN
        DECLARE @SavedShippingFee DECIMAL(18,2) = 0.00;
        SELECT @SavedShippingFee = ISNULL(ShippingFee, 0.00) FROM dbo.Orders WHERE Id = @OrderId;

        INSERT dbo.VoucherRedemptions(VoucherId, OrderId, DiscountAmount) 
        VALUES (@Id, @OrderId, @SavedShippingFee);

        UPDATE dbo.Orders 
        SET VoucherCode = UPPER(LTRIM(RTRIM(@Code))), 
            DiscountAmount = 0.00,
            ShippingFee = 0.00,
            UpdatedAt = SYSUTCDATETIME() 
        WHERE Id = @OrderId;
    END
    ELSE
    BEGIN
        INSERT dbo.VoucherRedemptions(VoucherId, OrderId, DiscountAmount) 
        VALUES (@Id, @OrderId, @Discount);

        UPDATE dbo.Orders 
        SET VoucherCode = UPPER(LTRIM(RTRIM(@Code))), 
            DiscountAmount = @Discount,
            UpdatedAt = SYSUTCDATETIME() 
        WHERE Id = @OrderId;
    END

    SELECT 
        VoucherCode AS Code, 
        Subtotal, 
        DiscountAmount, 
        Subtotal - DiscountAmount AS DiscountedSubtotal,
        @Type AS DiscountType
    FROM dbo.Orders 
    WHERE Id = @OrderId;
END;

GO

-- Stored Procedure (59): sp_ChangeShoppingState
CREATE OR ALTER PROCEDURE dbo.sp_ChangeShoppingState
    @UserId INT, @Operation NVARCHAR(30), @Id INT = NULL,
    @Quantity INT = NULL, @IsSelected BIT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRY
        BEGIN TRANSACTION;
        -- Serialize changes per account, including inserts into initially empty collections.
        DECLARE @Owner INT;
        SELECT @Owner = Id FROM dbo.Users WITH (UPDLOCK, ROWLOCK) WHERE Id = @UserId AND IsActive = 1;
        IF @Owner IS NULL THROW 53048, 'Account is unavailable.', 1;

        IF @Operation IN (N'AddCart', N'SetCart')
        BEGIN
            IF @Quantity IS NOT NULL AND (@Quantity < 0 OR @Quantity > 9999)
                THROW 53048, 'Quantity must be between 0 and 9999.', 1;
            IF @Operation = N'AddCart' AND (@Quantity IS NULL OR @Quantity = 0)
                THROW 53048, 'Quantity must be positive.', 1;
            DECLARE @Existing INT, @Next INT, @Stock INT;
            SELECT @Existing = Quantity FROM dbo.CartItems WITH (UPDLOCK, ROWLOCK)
                WHERE UserId = @UserId AND VariantId = @Id;
            SET @Next = CASE WHEN @Operation = N'AddCart' THEN ISNULL(@Existing, 0) + @Quantity
                             ELSE COALESCE(@Quantity, @Existing) END;
            IF @Next IS NULL THROW 53048, 'Cart item no longer exists.', 1;
            IF @Quantity IS NOT NULL AND @Next > 0
            BEGIN
                SELECT @Stock = i.CurrentStock - i.ReservedStock
                FROM dbo.v_VisibleProductVariants v
                JOIN dbo.Inventories i ON i.VariantId = v.Id
                WHERE v.Id = @Id;
                IF @Stock IS NULL OR @Next > @Stock OR @Next > 9999
                    THROW 53048, 'Requested quantity is unavailable.', 1;
            END;
            IF @Next = 0 DELETE dbo.CartItems WHERE UserId = @UserId AND VariantId = @Id;
            ELSE IF @Existing IS NULL
                INSERT dbo.CartItems(UserId, VariantId, Quantity, IsSelected)
                VALUES (@UserId, @Id, @Next, ISNULL(@IsSelected, 1));
            ELSE UPDATE dbo.CartItems SET Quantity = @Next, IsSelected = COALESCE(@IsSelected, IsSelected),
                UpdatedAt = SYSUTCDATETIME() WHERE UserId = @UserId AND VariantId = @Id;
        END
        ELSE IF @Operation = N'RemoveCart'
            DELETE dbo.CartItems WHERE UserId = @UserId AND VariantId = @Id;
        ELSE IF @Operation = N'ClearCart'
            DELETE dbo.CartItems WHERE UserId = @UserId;
        ELSE IF @Operation = N'SelectCart'
            UPDATE dbo.CartItems SET IsSelected = ISNULL(@IsSelected, 0), UpdatedAt = SYSUTCDATETIME() WHERE UserId = @UserId;
        ELSE IF @Operation = N'SaveFavorite'
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM dbo.v_VisibleProducts WHERE Id = @Id)
                THROW 53048, 'Product is unavailable.', 1;
            IF NOT EXISTS (SELECT 1 FROM dbo.Favorites WHERE UserId = @UserId AND ProductId = @Id)
                INSERT dbo.Favorites(UserId, ProductId) VALUES (@UserId, @Id);
        END
        ELSE IF @Operation = N'RemoveFavorite'
            DELETE dbo.Favorites WHERE UserId = @UserId AND ProductId = @Id;
        ELSE IF @Operation = N'ClearFavorites'
            DELETE dbo.Favorites WHERE UserId = @UserId;
        ELSE THROW 53048, 'Unsupported shopping operation.', 1;
        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH;
    -- Cart changes never reserve or decrement inventory; checkout owns allocation.
    EXEC dbo.sp_GetShoppingState @UserId;
END;

GO

-- Stored Procedure (60): sp_ChangeUserPassword
CREATE OR ALTER PROCEDURE dbo.sp_ChangeUserPassword
    @UserId INT,
    @NewPasswordHash NVARCHAR(512),
    @NewSalt NVARCHAR(128)
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE Id = @UserId AND IsActive = 1)
        THROW 53004, N'User account not found or inactive.', 1;

    IF @NewPasswordHash IS NULL OR LEN(@NewPasswordHash) = 0
        THROW 53005, N'Password hash is required.', 1;

    UPDATE dbo.Users
    SET PasswordHash = @NewPasswordHash,
        Salt = @NewSalt,
        UpdatedAt = SYSUTCDATETIME()
    WHERE Id = @UserId;

    SELECT 1 AS Success;
END;

GO

-- Stored Procedure (61): sp_ConfirmHitPayOrder
-- ----------------------------------------------------------------------------
-- 9. Procedure: dbo.sp_ConfirmHitPayOrder (Reservation-Aware Stock Verification)
-- ----------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_ConfirmHitPayOrder
    @OrderNumber NVARCHAR(50),
    @GatewayReference NVARCHAR(100)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF NULLIF(LTRIM(RTRIM(@GatewayReference)), N'') IS NULL
        THROW 52204, N'Payment reference is required.', 1;

    BEGIN TRANSACTION;

    DECLARE @OrderId INT,
            @Status NVARCHAR(50),
            @Total DECIMAL(18,2),
            @CustomerUserId INT;

    SELECT @OrderId = Id,
           @Status = Status,
           @Total = TotalAmount,
           @CustomerUserId = UserId
    FROM dbo.Orders WITH (UPDLOCK, ROWLOCK)
    WHERE OrderNumber = @OrderNumber AND OrderSource = N'ONLINE';

    IF @OrderId IS NULL
        THROW 52205, N'Online order not found.', 1;

    IF @Status = N'Processing' AND EXISTS
    (
        SELECT 1
        FROM dbo.Payments
        WHERE OrderId = @OrderId
          AND PaymentGateway = N'HitPay'
          AND GatewayReference = @GatewayReference
          AND Status = N'Completed'
    )
    BEGIN
        COMMIT TRANSACTION;
        SELECT @OrderId AS Id, CONVERT(BIT, 0) AS Processed;
        RETURN;
    END;

    IF @Status <> N'PendingPayment'
        THROW 52206, N'Order cannot accept this payment.', 1;

    DECLARE @Lines TABLE
    (
        VariantId INT PRIMARY KEY,
        Quantity INT NOT NULL,
        OldStock INT NOT NULL,
        OldReservedStock INT NOT NULL
    );

    DECLARE @VariantId INT,
            @Quantity INT,
            @OldStock INT,
            @OldReservedStock INT;

    DECLARE line_cursor CURSOR LOCAL FAST_FORWARD FOR
        SELECT VariantId, SUM(Quantity)
        FROM dbo.OrderItems
        WHERE OrderId = @OrderId
        GROUP BY VariantId
        ORDER BY VariantId;

    OPEN line_cursor;
    FETCH NEXT FROM line_cursor INTO @VariantId, @Quantity;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        SELECT @OldStock = CurrentStock,
               @OldReservedStock = ReservedStock
        FROM dbo.Inventories WITH (UPDLOCK, ROWLOCK)
        WHERE VariantId = @VariantId;

        -- Stock was already reserved for this order during checkout (via sp_ReserveStockAtomic).
        -- Physical stock must be sufficient to fulfill the quantity.
        IF @OldStock IS NULL OR @OldStock < @Quantity
            THROW 52207, N'Paid order has insufficient physical stock; manual resolution required.', 1;

        INSERT @Lines (VariantId, Quantity, OldStock, OldReservedStock)
        VALUES (@VariantId, @Quantity, @OldStock, @OldReservedStock);

        SET @OldStock = NULL;
        SET @OldReservedStock = NULL;
        FETCH NEXT FROM line_cursor INTO @VariantId, @Quantity;
    END;

    CLOSE line_cursor;
    DEALLOCATE line_cursor;

    -- Deduct physical stock and consume the reservation
    UPDATE i
    SET CurrentStock = i.CurrentStock - l.Quantity,
        ReservedStock = CASE
            WHEN i.ReservedStock >= l.Quantity THEN i.ReservedStock - l.Quantity
            ELSE 0
        END,
        UpdatedAt = SYSUTCDATETIME()
    FROM dbo.Inventories i
    INNER JOIN @Lines l ON l.VariantId = i.VariantId;

    INSERT dbo.StockAuditLogs
        (VariantId, UserId, ChangeType, PreviousStock, QuantityChanged, ReferenceNumber, Notes)
    SELECT VariantId, @CustomerUserId, N'ONLINE_SALE', OldStock, -Quantity,
           @OrderNumber, N'HitPay payment confirmed; reservation converted to sale.'
    FROM @Lines;

    INSERT dbo.Payments
        (OrderId, PaymentGateway, GatewayReference, Amount, Status, PaidAt)
    VALUES
        (@OrderId, N'HitPay', @GatewayReference, @Total, N'Completed', SYSUTCDATETIME());

    UPDATE dbo.Orders
    SET Status = N'Processing', UpdatedAt = SYSUTCDATETIME()
    WHERE Id = @OrderId;

    COMMIT TRANSACTION;
    SELECT @OrderId AS Id, CONVERT(BIT, 1) AS Processed;
END;

GO

-- Stored Procedure (62): sp_CreateOrder
-- 5. Stored Procedure: sp_CreateOrder (Updated for Delivery, Fees, and Address)
CREATE OR ALTER PROCEDURE dbo.sp_CreateOrder
    @OrderNumber NVARCHAR(50),
    @UserId INT = NULL,
    @CustomerName NVARCHAR(100),
    @CustomerEmail NVARCHAR(256),
    @CustomerPhone NVARCHAR(30),
    @OrderSource NVARCHAR(30) = 'ONLINE',
    @Status NVARCHAR(50) = 'Processing',
    @Subtotal DECIMAL(18,2),
    @DiscountAmount DECIMAL(18,2) = 0.00,
    @TotalAmount DECIMAL(18,2),
    @Notes NVARCHAR(500) = NULL,
    @ShippingMethod NVARCHAR(50) = 'Pickup',
    @ShippingFee DECIMAL(18,2) = 0.00,
    @ShippingRegion NVARCHAR(100) = NULL,
    @ShippingAddress NVARCHAR(300) = NULL,
    @ShippingBarangay NVARCHAR(100) = NULL,
    @ShippingCity NVARCHAR(100) = NULL,
    @ShippingProvince NVARCHAR(100) = NULL,
    @ShippingPostalCode NVARCHAR(20) = NULL,
    @DeliveryNotes NVARCHAR(500) = NULL,
    @NewOrderId INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    IF @ShippingFee IS NULL SET @ShippingFee = 0.00;
    IF @ShippingMethod IS NULL SET @ShippingMethod = 'Pickup';

    IF @Subtotal IS NULL OR @DiscountAmount IS NULL OR @TotalAmount IS NULL
       OR @Subtotal < 0 OR @DiscountAmount < 0 OR @DiscountAmount > @Subtotal
       OR @ShippingFee < 0
       OR @TotalAmount <> CONVERT(DECIMAL(18,2), @Subtotal - @DiscountAmount + @ShippingFee)
        THROW 51012, N'Order amounts are inconsistent.', 1;

    INSERT INTO dbo.Orders (
        OrderNumber, UserId, CustomerName, CustomerEmail, CustomerPhone,
        OrderSource, Status, Subtotal, DiscountAmount, Notes,
        ShippingMethod, ShippingFee, ShippingRegion, ShippingAddress,
        ShippingBarangay, ShippingCity, ShippingProvince, ShippingPostalCode,
        DeliveryNotes, CreatedAt
    ) VALUES (
        @OrderNumber, @UserId, @CustomerName, @CustomerEmail, @CustomerPhone,
        @OrderSource, @Status, @Subtotal, @DiscountAmount, @Notes,
        @ShippingMethod, @ShippingFee, @ShippingRegion, @ShippingAddress,
        @ShippingBarangay, @ShippingCity, @ShippingProvince, @ShippingPostalCode,
        @DeliveryNotes, SYSUTCDATETIME()
    );

    SET @NewOrderId = SCOPE_IDENTITY();
END;

GO

-- Stored Procedure (63): sp_CreatePhysicalSale
CREATE OR ALTER PROCEDURE dbo.sp_CreatePhysicalSale
    @OrderNumber NVARCHAR(50), 
    @ActorUserId INT = NULL,
    @CustomerName NVARCHAR(100), 
    @CustomerEmail NVARCHAR(256), 
    @CustomerPhone NVARCHAR(30),
    @OrderSource NVARCHAR(30), 
    @OrderStatus NVARCHAR(50), 
    @PaymentMethod NVARCHAR(50),
    @PaymentStatus NVARCHAR(50), 
    @Notes NVARCHAR(500), 
    @Items dbo.SaleLineInput READONLY,
    @CashTendered DECIMAL(18,2) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF NOT EXISTS (SELECT 1 FROM @Items) OR EXISTS (SELECT 1 FROM @Items WHERE Quantity <= 0)
        THROW 52201, N'Sale needs positive item quantities.', 1;

    IF @PaymentMethod NOT IN (N'Cash', N'Card_POS') OR
       (@OrderSource = N'INSTORE_POS' AND (@OrderStatus <> N'Completed' OR @PaymentStatus <> N'Completed')) OR
       (@OrderSource = N'ONLINE' AND (@OrderStatus <> N'Processing' OR @PaymentStatus <> N'Pending')) OR
       @OrderSource NOT IN (N'INSTORE_POS', N'ONLINE')
        THROW 52202, N'Invalid physical sale options.', 1;

    BEGIN TRANSACTION;

    DECLARE @Lines TABLE (VariantId INT PRIMARY KEY, Quantity INT, UnitPrice DECIMAL(18,2), OldStock INT);
    DECLARE @VariantId INT, @Quantity INT, @UnitPrice DECIMAL(18,2), @OldStock INT;
    DECLARE sale_cursor CURSOR LOCAL FAST_FORWARD FOR
        SELECT VariantId, SUM(Quantity) FROM @Items GROUP BY VariantId;
    OPEN sale_cursor;
    FETCH NEXT FROM sale_cursor INTO @VariantId, @Quantity;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        SELECT @OldStock = CurrentStock - ReservedStock,
               @UnitPrice = dbo.fn_CalculateEffectivePrice(p.BasePrice, v.PriceAdjustment,
                    p.DiscountPercentage, p.DiscountType, p.DiscountAmount,
                    p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive)
        FROM dbo.Inventories i WITH (UPDLOCK, ROWLOCK)
        JOIN dbo.ProductVariants v ON v.Id = i.VariantId
        JOIN dbo.ProductColors c ON c.Id = v.ProductColorId
        JOIN dbo.Products p ON p.Id = c.ProductId
        WHERE i.VariantId = @VariantId AND p.IsActive = 1 AND v.IsActive = 1;

        IF @OldStock IS NULL OR @OldStock < @Quantity
            THROW 52203, N'Insufficient stock available for physical sale.', 1;

        INSERT @Lines VALUES (@VariantId, @Quantity, @UnitPrice, @OldStock);
        SET @UnitPrice = NULL;
        SET @OldStock = NULL;
        FETCH NEXT FROM sale_cursor INTO @VariantId, @Quantity;
    END;
    CLOSE sale_cursor;
    DEALLOCATE sale_cursor;

    DECLARE @Subtotal DECIMAL(18,2) = (SELECT SUM(Quantity * UnitPrice) FROM @Lines);
    IF @OrderSource = N'INSTORE_POS' AND @PaymentMethod = N'Cash' AND
       (@CashTendered IS NULL OR @CashTendered < @Subtotal)
        THROW 52208, N'Cash tendered is less than the current sale total.', 1;

    INSERT dbo.Orders (OrderNumber, UserId, CustomerName, CustomerEmail, CustomerPhone,
        OrderSource, Status, Subtotal, DiscountAmount, Notes)
    VALUES (@OrderNumber, CASE WHEN @OrderSource = N'ONLINE' THEN @ActorUserId ELSE NULL END,
        @CustomerName, @CustomerEmail, @CustomerPhone,
        @OrderSource, @OrderStatus, @Subtotal, 0, @Notes);

    DECLARE @OrderId INT = CONVERT(INT, SCOPE_IDENTITY());
    UPDATE dbo.Orders SET CashTendered = @CashTendered WHERE Id = @OrderId;

    -- Capture snapshots inside SQL
    INSERT dbo.OrderItems (OrderId, VariantId, Quantity, UnitPrice, ProductName, SKU, ColorName, Size)
    SELECT 
        @OrderId, 
        l.VariantId, 
        l.Quantity, 
        l.UnitPrice,
        p.Name,
        v.SKU,
        c.Color,
        v.Size
    FROM @Lines l
    INNER JOIN dbo.ProductVariants v ON v.Id = l.VariantId
    INNER JOIN dbo.ProductColors c ON c.Id = v.ProductColorId
    INNER JOIN dbo.Products p ON p.Id = c.ProductId;

    UPDATE i SET CurrentStock = i.CurrentStock - l.Quantity, UpdatedAt = SYSUTCDATETIME()
    FROM dbo.Inventories i JOIN @Lines l ON l.VariantId = i.VariantId;

    INSERT dbo.StockAuditLogs (VariantId, UserId, ChangeType, PreviousStock, QuantityChanged, ReferenceNumber)
    SELECT VariantId, @ActorUserId, CASE WHEN @OrderSource = N'INSTORE_POS' THEN N'INSTORE_SALE' ELSE N'ONLINE_SALE' END,
           OldStock, -Quantity, @OrderNumber FROM @Lines;

    INSERT dbo.Payments (OrderId, PaymentGateway, Amount, Status, PaidAt)
    VALUES (@OrderId, @PaymentMethod, @Subtotal, @PaymentStatus,
        CASE WHEN @PaymentStatus = N'Completed' THEN SYSUTCDATETIME() ELSE NULL END);

    INSERT dbo.RestockAlerts (InventoryId, Severity)
    SELECT i.Id, CASE WHEN i.CurrentStock - i.ReservedStock = 0 THEN N'CRITICAL_ZERO' ELSE N'LOW_STOCK' END
    FROM dbo.Inventories i JOIN @Lines l ON l.VariantId = i.VariantId
    WHERE i.IsLowStock = 1 AND NOT EXISTS
        (SELECT 1 FROM dbo.RestockAlerts a WHERE a.InventoryId = i.Id AND a.IsDismissed = 0);

    COMMIT TRANSACTION;
    SELECT @OrderId AS Id;
END;

GO

-- Stored Procedure (64): sp_CreateReturnRequest
-- ----------------------------------------------------------------------------
-- 10. Procedure: dbo.sp_CreateReturnRequest (Safe Concurrency & Sequence)
-- ----------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_CreateReturnRequest
    @OrderId INT,
    @OrderItemId INT,
    @UserId INT = NULL,
    @RequestType NVARCHAR(20),
    @Reason NVARCHAR(50),
    @ExchangeVariantId INT = NULL,
    @CustomerNotes NVARCHAR(1000) = NULL,
    @NewRmaId INT OUTPUT,
    @NewRmaNumber NVARCHAR(30) OUTPUT,
    @Success BIT OUTPUT,
    @ErrorMessage NVARCHAR(255) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @OrderStatus NVARCHAR(50);
        SELECT @OrderStatus = Status FROM dbo.Orders WHERE Id = @OrderId;

        IF @OrderStatus IS NULL
        BEGIN
            SET @Success = 0;
            SET @ErrorMessage = N'Order does not exist.';
            ROLLBACK TRANSACTION;
            RETURN;
        END;

        IF @OrderStatus NOT IN (N'Completed', N'Delivered')
        BEGIN
            SET @Success = 0;
            SET @ErrorMessage = N'Only delivered or completed orders are eligible for return or exchange.';
            ROLLBACK TRANSACTION;
            RETURN;
        END;

        IF NOT EXISTS (SELECT 1 FROM dbo.OrderItems WHERE Id = @OrderItemId AND OrderId = @OrderId)
        BEGIN
            SET @Success = 0;
            SET @ErrorMessage = N'Order item does not belong to this order.';
            ROLLBACK TRANSACTION;
            RETURN;
        END;

        -- Concurrency locking on item active returns
        IF EXISTS (SELECT 1 FROM dbo.ReturnRequests WITH (UPDLOCK, HOLDLOCK) WHERE OrderItemId = @OrderItemId AND Status NOT IN (N'Rejected', N'Cancelled'))
        BEGIN
            SET @Success = 0;
            SET @ErrorMessage = N'An active return or exchange request already exists for this item.';
            ROLLBACK TRANSACTION;
            RETURN;
        END;

        -- Safe atomic sequence generation
        DECLARE @DatePrefix NVARCHAR(12) = N'RMA-' + FORMAT(SYSUTCDATETIME(), N'yyyyMMdd') + N'-';
                DECLARE @NextSeq BIGINT;
        BEGIN TRY
            SET @NextSeq = NEXT VALUE FOR dbo.Seq_RmaNumber;
        END TRY
        BEGIN CATCH
            SELECT @NextSeq = ISNULL(MAX(Id), 1000) + 1 FROM dbo.ReturnRequests;
        END CATCH
        SET @NewRmaNumber = @DatePrefix + RIGHT(N'0000' + CAST((@NextSeq % 10000) AS NVARCHAR(10)), 4);

        INSERT INTO dbo.ReturnRequests (
            RmaNumber,
            OrderId,
            OrderItemId,
            UserId,
            RequestType,
            Reason,
            ExchangeVariantId,
            CustomerNotes,
            Status,
            Restocked
        )
        VALUES (
            @NewRmaNumber,
            @OrderId,
            @OrderItemId,
            @UserId,
            @RequestType,
            @Reason,
            @ExchangeVariantId,
            @CustomerNotes,
            N'Pending',
            0
        );

        SET @NewRmaId = CONVERT(INT, SCOPE_IDENTITY());
        SET @Success = 1;
        SET @ErrorMessage = NULL;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        SET @Success = 0;
        SET @ErrorMessage = ERROR_MESSAGE();
    END CATCH;
END;

GO

-- Stored Procedure (65): sp_CustomerCancelOrder
CREATE OR ALTER PROCEDURE dbo.sp_CustomerCancelOrder
    @OrderId INT, @UserId INT = NULL, @UserEmail NVARCHAR(256) = NULL,
    @Reason NVARCHAR(255) = N'Customer requested cancellation', @Success BIT OUTPUT, @ErrorMessage NVARCHAR(255) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @OwnerId INT, @Status NVARCHAR(50), @Number NVARCHAR(50), @Committed BIT;
        SELECT @OwnerId = UserId, @Status = Status, @Number = OrderNumber
        FROM dbo.Orders WITH (UPDLOCK, ROWLOCK) WHERE Id = @OrderId;
        IF @UserId IS NULL OR @OwnerId IS NULL OR @OwnerId <> @UserId
            THROW 52302, N'You are not authorized to cancel this order.', 1;
        IF @Status NOT IN (N'PendingPayment', N'Processing') THROW 52303, N'This order can no longer be cancelled.', 1;
        SET @Committed = CASE WHEN EXISTS (SELECT 1 FROM dbo.StockAuditLogs WHERE ReferenceNumber = @Number AND ChangeType = N'ONLINE_SALE' AND QuantityChanged < 0) THEN 1 ELSE 0 END;
        IF @Committed = 1 EXEC dbo.sp_ChangeOrderInventory @OrderId, N'RESTORE', @UserId;
        ELSE EXEC dbo.sp_ChangeOrderInventory @OrderId, N'RELEASE', @UserId;
        UPDATE dbo.Orders SET Status = N'Cancelled',
            Notes = LEFT(CONCAT(Notes, N' | Cancelled by customer: ', @Reason,
                CASE WHEN EXISTS (SELECT 1 FROM dbo.Payments WHERE OrderId = @OrderId AND Status = N'Completed') THEN N' | Refund pending manual confirmation.' ELSE N'' END), 500),
            UpdatedAt = SYSUTCDATETIME() WHERE Id = @OrderId;
        -- Keep completed payment history intact. Cancellation alone does not prove a refund.
        UPDATE dbo.Payments SET Status = N'Cancelled' WHERE OrderId = @OrderId AND Status IN (N'Pending', N'Failed');
        EXEC dbo.sp_RefreshOrderStockAlerts @OrderId;
        COMMIT TRANSACTION;
        SET @Success = 1; SET @ErrorMessage = NULL;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        SET @Success = 0; SET @ErrorMessage = ERROR_MESSAGE();
    END CATCH;
END;

GO

-- Stored Procedure (66): sp_DeductStockAtomic
CREATE OR ALTER PROCEDURE dbo.sp_DeductStockAtomic
    @VariantId INT,
    @Quantity INT,
    @UserId INT = NULL,
    @ChangeType NVARCHAR(50), -- 'ONLINE_SALE' or 'INSTORE_SALE'
    @OrderNumber NVARCHAR(100),
    @RemainingStock INT OUTPUT,
    @Success BIT OUTPUT,
    @ErrorMessage NVARCHAR(255) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    SET @Success = 0;
    SET @RemainingStock = NULL;
    SET @ErrorMessage = NULL;
    IF @Quantity IS NULL OR @Quantity <= 0
    BEGIN
        SET @ErrorMessage = N'Quantity must be greater than zero.';
        RETURN;
    END;
    IF @ChangeType NOT IN (N'ONLINE_SALE', N'INSTORE_SALE') OR @ChangeType IS NULL
    BEGIN
        SET @ErrorMessage = N'Invalid sale change type.';
        RETURN;
    END;

    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @CurrentStock INT, @ReservedStock INT;

        -- Pessimistic locking of the inventory row
        SELECT @CurrentStock = CurrentStock, @ReservedStock = ReservedStock
        FROM dbo.Inventories WITH (UPDLOCK, ROWLOCK)
        WHERE VariantId = @VariantId;

        IF @CurrentStock IS NULL
        BEGIN
            SET @Success = 0;
            SET @ErrorMessage = 'Variant inventory record not found.';
            ROLLBACK TRANSACTION;
            RETURN;
        END

        IF @CurrentStock - @ReservedStock < @Quantity
        BEGIN
            SET @Success = 0;
            SET @RemainingStock = @CurrentStock;
            SET @ErrorMessage = CONCAT('Insufficient stock. Available: ', @CurrentStock - @ReservedStock, ', Requested: ', @Quantity);
            ROLLBACK TRANSACTION;
            RETURN;
        END

        -- Perform atomic deduction
        UPDATE dbo.Inventories
        SET CurrentStock = CurrentStock - @Quantity,
            UpdatedAt = SYSUTCDATETIME()
        WHERE VariantId = @VariantId AND CurrentStock - ReservedStock >= @Quantity;

        IF @@ROWCOUNT <> 1
            THROW 51010, N'Inventory changed during deduction.', 1;

        SET @RemainingStock = @CurrentStock - @Quantity;

        -- Record in audit log
        INSERT INTO dbo.StockAuditLogs (
            VariantId, UserId, ChangeType, PreviousStock, QuantityChanged, ReferenceNumber, Notes
        ) VALUES (
            @VariantId, @UserId, @ChangeType, @CurrentStock, -@Quantity, @OrderNumber, 
            CONCAT('Stock deducted via ', @ChangeType)
        );

        -- If remaining stock reaches or falls below reorder point, trigger alert
        DECLARE @ReorderPoint INT, @InvId INT;
        SELECT @InvId = Id, @ReorderPoint = ReorderPoint FROM dbo.Inventories WHERE VariantId = @VariantId;

        IF @RemainingStock - @ReservedStock <= @ReorderPoint
        BEGIN
            IF EXISTS (SELECT 1 FROM dbo.RestockAlerts WHERE InventoryId = @InvId AND IsDismissed = 0)
                UPDATE dbo.RestockAlerts
                SET Severity = CASE WHEN @RemainingStock - @ReservedStock = 0 THEN N'CRITICAL_ZERO' ELSE N'LOW_STOCK' END
                WHERE InventoryId = @InvId AND IsDismissed = 0;
            ELSE
                INSERT INTO dbo.RestockAlerts (InventoryId, Severity)
                VALUES (@InvId, CASE WHEN @RemainingStock - @ReservedStock = 0 THEN N'CRITICAL_ZERO' ELSE N'LOW_STOCK' END);
        END

        COMMIT TRANSACTION;

        SET @Success = 1;
        SET @ErrorMessage = NULL;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        SET @Success = 0;
        SET @ErrorMessage = ERROR_MESSAGE();
    END CATCH
END;

GO

-- Stored Procedure (67): sp_DeleteUserAddress
CREATE OR ALTER PROCEDURE dbo.sp_DeleteUserAddress
    @Id INT,
    @UserId INT
AS
BEGIN
    SET NOCOUNT ON;

    DELETE FROM dbo.UserAddresses
    WHERE Id = @Id AND UserId = @UserId;

    -- If deleted address was default, set the newest remaining address as default
    IF NOT EXISTS (SELECT 1 FROM dbo.UserAddresses WHERE UserId = @UserId AND IsDefault = 1)
    BEGIN
        DECLARE @NewDefaultId INT;
        SELECT TOP 1 @NewDefaultId = Id 
        FROM dbo.UserAddresses 
        WHERE UserId = @UserId 
        ORDER BY Id DESC;

        IF @NewDefaultId IS NOT NULL
        BEGIN
            UPDATE dbo.UserAddresses
            SET IsDefault = 1,
                UpdatedAt = SYSUTCDATETIME()
            WHERE Id = @NewDefaultId;
        END
    END

    SELECT 1 AS Success;
END;

GO

-- Stored Procedure (68): sp_GetBrands
CREATE OR ALTER PROCEDURE dbo.sp_GetBrands
AS
BEGIN
    SET NOCOUNT ON;

    SELECT 
        b.Id,
        b.Name,
        b.LogoUrl,
        b.Website,
        COUNT(p.Id) AS ProductCount
    FROM dbo.Brands b
    LEFT JOIN dbo.v_VisibleProducts p ON b.Id = p.BrandId AND p.IsActive = 1
        AND EXISTS (
            SELECT 1 FROM dbo.v_VisibleProductColors pc
            JOIN dbo.v_VisibleProductVariants pv ON pv.ProductColorId = pc.Id
            WHERE pc.ProductId = p.Id AND pv.IsActive = 1
        )
    WHERE b.IsActive = 1
    GROUP BY b.Id, b.Name, b.LogoUrl, b.Website
    HAVING COUNT(p.Id) > 0
    ORDER BY b.Name ASC;
END;

GO

-- Stored Procedure (69): sp_GetCategories
CREATE OR ALTER PROCEDURE dbo.sp_GetCategories
AS
BEGIN
    SET NOCOUNT ON;

    SELECT 
        c.Id,
        c.Name,
        c.Slug,
        c.Description,
        c.DisplayOrder,
        COUNT(p.Id) AS ProductCount
    FROM dbo.Categories c
    LEFT JOIN dbo.v_VisibleProducts p ON c.Id = p.CategoryId AND p.IsActive = 1
        AND EXISTS (
            SELECT 1 FROM dbo.v_VisibleProductColors pc
            JOIN dbo.v_VisibleProductVariants pv ON pv.ProductColorId = pc.Id
            WHERE pc.ProductId = p.Id AND pv.IsActive = 1
        )
    GROUP BY c.Id, c.Name, c.Slug, c.Description, c.DisplayOrder
    ORDER BY c.DisplayOrder ASC;
END;

GO

-- Stored Procedure (70): sp_GetCustomerReturnRequests
CREATE OR ALTER PROCEDURE dbo.sp_GetCustomerReturnRequests
    @OrderId INT = NULL,
    @UserId INT = NULL
AS
BEGIN
    SET NOCOUNT ON;

    SELECT 
        rma.Id,
        rma.RmaNumber,
        rma.OrderId,
        o.OrderNumber,
        rma.OrderItemId,
        oi.VariantId,
        p.Name AS ProductName,
        pc.Color AS ColorName,
        pv.Size,
        oi.Quantity,
        oi.UnitPrice,
        p.MainImageUrl,
        rma.UserId,
        rma.RequestType,
        rma.Reason,
        rma.ExchangeVariantId,
        rma.CustomerNotes,
        rma.Status,
        rma.ResolutionType,
        rma.RefundAmount,
        rma.Restocked,
        rma.AdminNotes,
        rma.CreatedAt,
        rma.UpdatedAt
    FROM dbo.ReturnRequests rma
    INNER JOIN dbo.Orders o ON o.Id = rma.OrderId
    INNER JOIN dbo.OrderItems oi ON oi.Id = rma.OrderItemId
    INNER JOIN dbo.ProductVariants pv ON pv.Id = oi.VariantId
    INNER JOIN dbo.ProductColors pc ON pc.Id = pv.ProductColorId
    INNER JOIN dbo.Products p ON p.Id = pc.ProductId
    WHERE (@OrderId IS NULL OR rma.OrderId = @OrderId)
      AND (@UserId IS NULL OR rma.UserId = @UserId)
    ORDER BY rma.CreatedAt DESC;
END;

GO

-- Stored Procedure (71): sp_GetInventoryList
CREATE OR ALTER PROCEDURE dbo.sp_GetInventoryList
    @LowStockOnly BIT = 0,
    @Search NVARCHAR(200) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    SELECT 
        i.Id AS InventoryId,
        pv.Id AS VariantId,
        p.Name AS ProductName,
        b.Name AS Brand,
        pv.SKU,
        pv.Size,
        pc.Color,
        i.CurrentStock,
        i.ReservedStock,
        i.ReorderPoint,
        i.IsLowStock,
        i.LastRestockedAt
    FROM dbo.v_VisibleInventories i
    INNER JOIN dbo.v_VisibleProductVariants pv ON i.VariantId = pv.Id
    INNER JOIN dbo.v_VisibleProductColors pc ON pv.ProductColorId = pc.Id
    INNER JOIN dbo.v_VisibleProducts p ON pc.ProductId = p.Id
    INNER JOIN dbo.Brands b ON p.BrandId = b.Id
    WHERE (@LowStockOnly = 0 OR i.IsLowStock = 1)
      AND (@Search IS NULL OR p.Name LIKE '%' + @Search + '%' OR pv.SKU LIKE '%' + @Search + '%')
    ORDER BY i.IsLowStock DESC, i.CurrentStock ASC;
END;

GO

-- Stored Procedure (72): sp_GetInventoryStatusByVariantId
CREATE OR ALTER PROCEDURE dbo.sp_GetInventoryStatusByVariantId
    @VariantId INT
AS
BEGIN
    SET NOCOUNT ON;

    SELECT 
        i.Id AS InventoryId,
        pv.Id AS VariantId,
        p.Name AS ProductName,
        b.Name AS Brand,
        pv.SKU,
        pv.Size,
        pc.Color,
        i.CurrentStock,
        i.ReservedStock,
        i.ReorderPoint,
        i.IsLowStock,
        i.LastRestockedAt
    FROM dbo.v_VisibleInventories i
    INNER JOIN dbo.v_VisibleProductVariants pv ON i.VariantId = pv.Id
    INNER JOIN dbo.v_VisibleProductColors pc ON pv.ProductColorId = pc.Id
    INNER JOIN dbo.v_VisibleProducts p ON pc.ProductId = p.Id
    INNER JOIN dbo.Brands b ON p.BrandId = b.Id
    WHERE pv.Id = @VariantId;
END;

GO

-- Stored Procedure (73): sp_GetOrderDetails
-- 1. STORED PROCEDURE: sp_GetOrderDetails
-- =====================================================================================
CREATE OR ALTER PROCEDURE dbo.sp_GetOrderDetails
    @OrderNumber NVARCHAR(100) = NULL,
    @OrderId INT = NULL,
    @PaymentReference NVARCHAR(100) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @ResolvedId INT;

    IF @OrderId IS NOT NULL
        SET @ResolvedId = @OrderId;
    ELSE IF @OrderNumber IS NOT NULL
    BEGIN
        SELECT @ResolvedId = Id FROM dbo.Orders WHERE OrderNumber = @OrderNumber;
        -- Fallback: check if @OrderNumber is a HitPay / Payment GatewayReference
        IF @ResolvedId IS NULL
        BEGIN
            SELECT TOP 1 @ResolvedId = p.OrderId 
            FROM dbo.Payments p 
            WHERE p.GatewayReference = @OrderNumber
            ORDER BY p.Id DESC;
        END
    END
    ELSE IF @PaymentReference IS NOT NULL
    BEGIN
        SELECT TOP 1 @ResolvedId = p.OrderId 
        FROM dbo.Payments p 
        WHERE p.GatewayReference = @PaymentReference
        ORDER BY p.Id DESC;
    END

    IF @ResolvedId IS NULL
        THROW 51018, N'Order not found.', 1;

    -- Result Set 1: Order Header
    SELECT
        o.Id,
        o.OrderNumber,
        o.UserId,
        o.CustomerName,
        o.CustomerEmail,
        o.CustomerPhone,
        o.OrderSource,
        o.Status,
        o.Subtotal,
        o.DiscountAmount,
        o.VoucherCode,
        o.CashTendered,
        o.TotalAmount,
        o.ShippingMethod,
        o.ShippingFee,
        o.ShippingRegion,
        o.ShippingAddress,
        o.ShippingBarangay,
        o.ShippingCity,
        o.ShippingProvince,
        o.ShippingPostalCode,
        o.Courier,
        o.TrackingNumber,
        o.DeliveryNotes,
        o.Notes,
        o.CreatedAt,
        o.UpdatedAt,
        (SELECT COUNT(*) FROM dbo.ReturnRequests rr WHERE rr.OrderId = o.Id) AS RmaCount,
        (SELECT TOP 1 rr.RequestType FROM dbo.ReturnRequests rr WHERE rr.OrderId = o.Id ORDER BY rr.Id DESC) AS LatestRmaType,
        (SELECT TOP 1 rr.Status FROM dbo.ReturnRequests rr WHERE rr.OrderId = o.Id ORDER BY rr.Id DESC) AS LatestRmaStatus,
        (SELECT TOP 1 rr.ResolutionType FROM dbo.ReturnRequests rr WHERE rr.OrderId = o.Id ORDER BY rr.Id DESC) AS LatestRmaResolution
    FROM dbo.Orders o
    WHERE o.Id = @ResolvedId;

    -- Result Set 2: Order Items
    SELECT
        oi.Id,
        oi.OrderId,
        oi.VariantId,
        c.ProductId AS ProductId,
        oi.Quantity,
        oi.UnitPrice,
        oi.TotalPrice,
        ISNULL(NULLIF(oi.ProductName, N''), p.Name) AS ProductName,
        p.Slug AS ProductSlug,
        p.MainImageUrl,
        ISNULL(NULLIF(oi.ColorName, N''), c.Color) AS Color,
        ISNULL(NULLIF(oi.Size, N''), v.Size) AS Size,
        ISNULL(NULLIF(oi.SKU, N''), v.SKU) AS SKU,
        (SELECT TOP 1 rr.Id FROM dbo.ReturnRequests rr WHERE rr.OrderItemId = oi.Id ORDER BY rr.Id DESC) AS RmaId,
        (SELECT TOP 1 rr.RmaNumber FROM dbo.ReturnRequests rr WHERE rr.OrderItemId = oi.Id ORDER BY rr.Id DESC) AS RmaNumber,
        (SELECT TOP 1 rr.RequestType FROM dbo.ReturnRequests rr WHERE rr.OrderItemId = oi.Id ORDER BY rr.Id DESC) AS RmaType,
        (SELECT TOP 1 rr.Status FROM dbo.ReturnRequests rr WHERE rr.OrderItemId = oi.Id ORDER BY rr.Id DESC) AS RmaStatus,
        (SELECT TOP 1 rr.ResolutionType FROM dbo.ReturnRequests rr WHERE rr.OrderItemId = oi.Id ORDER BY rr.Id DESC) AS RmaResolution,
        (SELECT TOP 1 pr.Id FROM dbo.ProductReviews pr WHERE pr.OrderId = oi.OrderId AND pr.ProductId = c.ProductId) AS ReviewId
    FROM dbo.OrderItems oi
    LEFT JOIN dbo.ProductVariants v ON oi.VariantId = v.Id
    LEFT JOIN dbo.ProductColors c ON v.ProductColorId = c.Id
    LEFT JOIN dbo.Products p ON c.ProductId = p.Id
    WHERE oi.OrderId = @ResolvedId;

    -- Result Set 3: Payments
    SELECT
        py.Id,
        py.OrderId,
        py.PaymentGateway,
        py.GatewayReference,
        py.Amount,
        py.Status,
        py.PaidAt,
        py.CreatedAt
    FROM dbo.Payments py
    WHERE py.OrderId = @ResolvedId 
    ORDER BY py.Id DESC;
END;

GO

-- Stored Procedure (74): sp_GetProductById
-- ----------------------------------------------------------------------------
-- 5. Update Procedure: dbo.sp_GetProductById
-- ----------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_GetProductById
    @Id INT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @Now DATETIME2 = SYSUTCDATETIME();

    SELECT
        p.Id,
        p.Name,
        p.Slug,
        b.Name AS Brand,
        c.Name AS Category,
        p.BasePrice,
        p.DiscountPercentage,
        p.DiscountType,
        p.DiscountAmount,
        p.DiscountStartDate,
        p.DiscountEndDate,
        CONVERT(BIT, CASE
            WHEN ISNULL(p.DiscountIsActive, 1) = 1
                 AND (p.DiscountStartDate IS NULL OR p.DiscountStartDate <= @Now)
                 AND (p.DiscountEndDate IS NULL OR p.DiscountEndDate >= @Now)
                 AND (p.DiscountPercentage > 0 OR (UPPER(LTRIM(RTRIM(ISNULL(p.DiscountType, '')))) IN (N'FIXED_AMOUNT', N'FIXEDAMOUNT') AND p.DiscountAmount > 0))
            THEN 1 ELSE 0
        END) AS IsDiscountActive,
        CONVERT(BIT, CASE
            WHEN ISNULL(p.DiscountIsActive, 1) = 1
                 AND (p.DiscountStartDate IS NULL OR p.DiscountStartDate <= @Now)
                 AND (p.DiscountEndDate IS NULL OR p.DiscountEndDate >= @Now)
                 AND (p.DiscountPercentage > 0 OR (UPPER(LTRIM(RTRIM(ISNULL(p.DiscountType, '')))) IN (N'FIXED_AMOUNT', N'FIXEDAMOUNT') AND p.DiscountAmount > 0))
            THEN 1 ELSE 0
        END) AS HasActiveDiscount,
        dbo.fn_CalculateEffectivePrice(p.BasePrice, 0, p.DiscountPercentage,
            p.DiscountType, p.DiscountAmount, p.DiscountStartDate,
            p.DiscountEndDate, p.DiscountIsActive) AS EffectivePrice,
        review.Rating,
        review.ReviewCount,
        orders.OrderCount,
        p.MainImageUrl,
        p.Description,
        p.PublicationStatus
    FROM dbo.v_VisibleProducts p
    INNER JOIN dbo.Brands b ON p.BrandId = b.Id
    INNER JOIN dbo.Categories c ON p.CategoryId = c.Id
    OUTER APPLY
    (
        SELECT CAST(COALESCE(AVG(CAST(r.Rating AS DECIMAL(9,2))), 0) AS DECIMAL(3,2)) AS Rating,
               COUNT(*) AS ReviewCount
        FROM dbo.ProductReviews r
        WHERE r.ProductId = p.Id AND r.IsHidden = 0
    ) review
    OUTER APPLY
    (
        SELECT COUNT(DISTINCT oi.OrderId) AS OrderCount
        FROM dbo.v_VisibleProductColors pc
        INNER JOIN dbo.v_VisibleProductVariants pv ON pv.ProductColorId = pc.Id
        INNER JOIN dbo.OrderItems oi ON oi.VariantId = pv.Id
        INNER JOIN dbo.Orders o ON o.Id = oi.OrderId
        WHERE pc.ProductId = p.Id AND o.Status <> N'Cancelled'
    ) orders
    WHERE p.Id = @Id AND p.IsActive = 1;

    SELECT
        pv.Id,
        pc.ProductId,
        pv.SKU,
        pv.Size,
        pc.Color,
        pc.ColorHex,
        pv.PriceAdjustment,
        dbo.fn_CalculateEffectivePrice(p.BasePrice, pv.PriceAdjustment,
            p.DiscountPercentage, p.DiscountType, p.DiscountAmount,
            p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive) AS EffectivePrice,
        ISNULL(i.CurrentStock, 0) AS CurrentStock,
        ISNULL(i.ReservedStock, 0) AS ReservedStock,
        ISNULL(i.CurrentStock, 0) - ISNULL(i.ReservedStock, 0) AS AvailableStock,
        ISNULL(i.IsLowStock, 0) AS IsLowStock,
        p.DiscountType,
        p.DiscountAmount,
        p.DiscountStartDate,
        p.DiscountEndDate,
        CONVERT(BIT, CASE
            WHEN ISNULL(p.DiscountIsActive, 1) = 1
                 AND (p.DiscountStartDate IS NULL OR p.DiscountStartDate <= @Now)
                 AND (p.DiscountEndDate IS NULL OR p.DiscountEndDate >= @Now)
                 AND (p.DiscountPercentage > 0 OR (UPPER(LTRIM(RTRIM(ISNULL(p.DiscountType, '')))) IN (N'FIXED_AMOUNT', N'FIXEDAMOUNT') AND p.DiscountAmount > 0))
            THEN 1 ELSE 0
        END) AS HasActiveDiscount
    FROM dbo.v_VisibleProductVariants pv
    INNER JOIN dbo.v_VisibleProductColors pc ON pv.ProductColorId = pc.Id
    INNER JOIN dbo.v_VisibleProducts p ON pc.ProductId = p.Id
    LEFT JOIN dbo.v_VisibleInventories i ON pv.Id = i.VariantId
    WHERE pc.ProductId = @Id AND pv.IsActive = 1
    ORDER BY pv.Id ASC;

    SELECT ImageUrl,
           COALESCE(AltText, N'Product view') AS AltText,
           CONVERT(INT, DisplayOrder) AS DisplayOrder
    FROM dbo.ProductGalleryImages
    WHERE ProductId = @Id AND IsActive = 1
    ORDER BY DisplayOrder ASC, Id ASC;
END;

GO

-- Stored Procedure (75): sp_GetProductBySlug
-- ----------------------------------------------------------------------------
-- 6. Update Procedure: dbo.sp_GetProductBySlug
-- ----------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_GetProductBySlug
    @Slug NVARCHAR(220)
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @Id INT;
    SELECT @Id = Id FROM dbo.v_VisibleProducts WHERE Slug = @Slug;

    IF @Id IS NULL
    BEGIN
        SELECT TOP 0 1 AS ProductNotFound;
        RETURN;
    END

    EXEC dbo.sp_GetProductById @Id = @Id;
END;

GO

-- Stored Procedure (76): sp_GetProductReviews
-- 1. STORED PROCEDURE: sp_GetProductReviews
-- Allows logged-in users to view their own reviews even if hidden (@CurrentUserId)
-- =====================================================================================
CREATE OR ALTER PROCEDURE dbo.sp_GetProductReviews
    @ProductId INT,
    @IncludeHidden BIT = 0,
    @CurrentUserId INT = NULL
AS
BEGIN
    SET NOCOUNT ON;

    SELECT 
        reviews.Id,
        reviews.ProductId,
        reviews.UserId,
        reviews.OrderId,
        reviews.ReviewerName,
        reviews.Rating,
        reviews.Title,
        reviews.Comment,
        reviews.IsVerifiedPurchase,
        (SELECT COUNT(*) FROM dbo.ReviewReports reports WHERE reports.ReviewId = reviews.Id) AS FlagCount,
        reviews.IsHidden,
        reviews.CreatedAt
    FROM dbo.ProductReviews reviews
    WHERE reviews.ProductId = @ProductId
      AND (
          @IncludeHidden = 1 
          OR reviews.IsHidden = 0 
          OR (reviews.UserId IS NOT NULL AND @CurrentUserId IS NOT NULL AND reviews.UserId = @CurrentUserId)
      )
    ORDER BY 
        -- If current user review is hidden, float it to top so user sees their own review status
        CASE WHEN reviews.UserId = @CurrentUserId AND reviews.IsHidden = 1 THEN 0 ELSE 1 END,
        reviews.CreatedAt DESC;
END;

GO

-- Stored Procedure (77): sp_GetProductsPaged
-- ----------------------------------------------------------------------------
-- 4. Update Procedure: dbo.sp_GetProductsPaged
-- ----------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_GetProductsPaged
    @CategoryId INT = NULL,
    @BrandId INT = NULL,
    @Brand NVARCHAR(200) = NULL,
    @Category NVARCHAR(100) = NULL,
    @RidingStyle NVARCHAR(50) = NULL, -- Deprecated, kept for backward compatibility
    @Search NVARCHAR(200) = NULL,
    @OnSale BIT = 0,
    @MinPrice DECIMAL(18,2) = NULL,
    @MaxPrice DECIMAL(18,2) = NULL,
    @Colors NVARCHAR(200) = NULL,
    @Sizes NVARCHAR(100) = NULL,
    @SortBy NVARCHAR(50) = 'popular',
    @PageNumber INT = 1,
    @PageSize INT = 9,
    @TotalCount INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    SET @Search = NULLIF(LTRIM(RTRIM(@Search)), N'');
    SET @Brand = NULLIF(LTRIM(RTRIM(@Brand)), N'');
    SET @Colors = NULLIF(LTRIM(RTRIM(@Colors)), N'');
    SET @Sizes = NULLIF(LTRIM(RTRIM(@Sizes)), N'');
    IF @PageNumber IS NULL OR @PageNumber < 1 SET @PageNumber = 1;
    IF @PageSize IS NULL OR @PageSize < 1 SET @PageSize = 9;
    IF @PageSize > 100 SET @PageSize = 100;

    DECLARE @Now DATETIME2 = SYSUTCDATETIME();

    -- Calculate total count
    SELECT @TotalCount = COUNT(*)
    FROM dbo.v_VisibleProducts p
    INNER JOIN dbo.Brands b ON p.BrandId = b.Id
    INNER JOIN dbo.Categories c ON p.CategoryId = c.Id
    WHERE p.IsActive = 1
      AND (
          ISNULL(@OnSale, 0) = 0 
          OR (
              (p.DiscountPercentage > 0 OR (p.DiscountType = N'FIXED_AMOUNT' AND p.DiscountAmount > 0))
              AND ISNULL(p.DiscountIsActive, 1) = 1
              AND (p.DiscountStartDate IS NULL OR p.DiscountStartDate <= @Now)
              AND (p.DiscountEndDate IS NULL OR p.DiscountEndDate >= @Now)
          )
      )
      AND (@CategoryId IS NULL OR p.CategoryId = @CategoryId)
      AND (@BrandId IS NULL OR p.BrandId = @BrandId)
      AND (@Brand IS NULL OR @Brand = 'all' OR b.Name = @Brand OR CHARINDEX(N',' + UPPER(b.Name) + N',', N',' + UPPER(@Brand) + N',') > 0)
      AND (@Category IS NULL OR @Category = 'all' OR c.Slug = @Category OR c.Name LIKE '%' + @Category + '%')
      AND (
          @Search IS NULL 
          OR p.Name LIKE N'%' + @Search + N'%'
          OR b.Name LIKE N'%' + @Search + N'%'
          OR c.Name LIKE N'%' + @Search + N'%'
          OR p.Description LIKE N'%' + @Search + N'%'
          OR EXISTS (
              SELECT 1 
              FROM dbo.v_VisibleProductColors pc_s
              JOIN dbo.v_VisibleProductVariants pv_s ON pv_s.ProductColorId = pc_s.Id
              WHERE pc_s.ProductId = p.Id AND pv_s.SKU LIKE N'%' + @Search + N'%'
          )
      )
      AND (@MinPrice IS NULL OR dbo.fn_CalculateEffectivePrice(p.BasePrice, 0, p.DiscountPercentage, p.DiscountType, p.DiscountAmount, p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive) >= @MinPrice)
      AND (@MaxPrice IS NULL OR dbo.fn_CalculateEffectivePrice(p.BasePrice, 0, p.DiscountPercentage, p.DiscountType, p.DiscountAmount, p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive) <= @MaxPrice)
      AND EXISTS
      (
          SELECT 1
          FROM dbo.v_VisibleProductColors pc
          JOIN dbo.v_VisibleProductVariants pv ON pv.ProductColorId = pc.Id
          WHERE pc.ProductId = p.Id AND pv.IsActive = 1
            AND (@Colors IS NULL OR CHARINDEX(N',' + UPPER(dbo.fn_BaseColorFromHex(pc.ColorHex)) + N',', N',' + UPPER(@Colors) + N',') > 0)
            AND (@Sizes IS NULL OR CHARINDEX(N',' + UPPER(pv.Size) + N',', N',' + UPPER(@Sizes) + N',') > 0)
      );

    -- Paged rows
    SELECT 
        p.Id,
        p.Name,
        p.Slug,
        b.Name AS Brand,
        c.Name AS Category,
        p.BasePrice,
        p.DiscountPercentage,
        p.DiscountType,
        p.DiscountAmount,
        p.DiscountStartDate,
        p.DiscountEndDate,
        CASE 
            WHEN ISNULL(p.DiscountIsActive, 1) = 1 
                 AND (p.DiscountStartDate IS NULL OR p.DiscountStartDate <= @Now)
                 AND (p.DiscountEndDate IS NULL OR p.DiscountEndDate >= @Now)
                 AND (p.DiscountPercentage > 0 OR (UPPER(LTRIM(RTRIM(ISNULL(p.DiscountType, '')))) IN (N'FIXED_AMOUNT', N'FIXEDAMOUNT') AND p.DiscountAmount > 0))
            THEN 1 
            ELSE 0 
        END AS HasActiveDiscount,
        CASE 
            WHEN ISNULL(p.DiscountIsActive, 1) = 1 
                 AND (p.DiscountStartDate IS NULL OR p.DiscountStartDate <= @Now)
                 AND (p.DiscountEndDate IS NULL OR p.DiscountEndDate >= @Now)
                 AND (p.DiscountPercentage > 0 OR (UPPER(LTRIM(RTRIM(ISNULL(p.DiscountType, '')))) IN (N'FIXED_AMOUNT', N'FIXEDAMOUNT') AND p.DiscountAmount > 0))
            THEN 1 
            ELSE 0 
        END AS IsDiscountActive,
        dbo.fn_CalculateEffectivePrice(p.BasePrice, 0, p.DiscountPercentage, p.DiscountType, p.DiscountAmount, p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive) AS EffectivePrice,
        review.Rating,
        review.ReviewCount,
        p.MainImageUrl,
        p.Description,
        p.PublicationStatus,
        sales.UnitsSold
    FROM dbo.v_VisibleProducts p
    INNER JOIN dbo.Brands b ON p.BrandId = b.Id
    INNER JOIN dbo.Categories c ON c.Id = p.CategoryId
    OUTER APPLY (
        SELECT CAST(COALESCE(AVG(CAST(r.Rating AS DECIMAL(9,2))), 0) AS DECIMAL(3,2)) AS Rating,
               COUNT(*) AS ReviewCount
        FROM dbo.ProductReviews r
        WHERE r.ProductId = p.Id AND r.IsHidden = 0
    ) review
    OUTER APPLY (
        SELECT ISNULL(SUM(oi.Quantity), 0) AS UnitsSold
        FROM dbo.OrderItems oi
        INNER JOIN dbo.ProductVariants pv ON pv.Id = oi.VariantId
        INNER JOIN dbo.ProductColors pc ON pc.Id = pv.ProductColorId
        INNER JOIN dbo.Orders o ON o.Id = oi.OrderId
        WHERE pc.ProductId = p.Id
          AND o.Status NOT IN (N'Cancelled', N'Refunded', N'PendingPayment')
    ) sales
    WHERE p.IsActive = 1
      AND (
          ISNULL(@OnSale, 0) = 0 
          OR (
              (p.DiscountPercentage > 0 OR (UPPER(LTRIM(RTRIM(ISNULL(p.DiscountType, '')))) IN (N'FIXED_AMOUNT', N'FIXEDAMOUNT') AND p.DiscountAmount > 0))
              AND ISNULL(p.DiscountIsActive, 1) = 1
              AND (p.DiscountStartDate IS NULL OR p.DiscountStartDate <= @Now)
              AND (p.DiscountEndDate IS NULL OR p.DiscountEndDate >= @Now)
          )
      )
      AND (@CategoryId IS NULL OR p.CategoryId = @CategoryId)
      AND (@BrandId IS NULL OR p.BrandId = @BrandId)
      AND (@Brand IS NULL OR @Brand = 'all' OR b.Name = @Brand OR CHARINDEX(N',' + UPPER(b.Name) + N',', N',' + UPPER(@Brand) + N',') > 0)
      AND (@Category IS NULL OR @Category = 'all' OR c.Slug = @Category OR c.Name LIKE '%' + @Category + '%')
      AND (
          @Search IS NULL 
          OR p.Name LIKE N'%' + @Search + N'%'
          OR b.Name LIKE N'%' + @Search + N'%'
          OR c.Name LIKE N'%' + @Search + N'%'
          OR p.Description LIKE N'%' + @Search + N'%'
          OR EXISTS (
              SELECT 1 
              FROM dbo.v_VisibleProductColors pc_s
              JOIN dbo.v_VisibleProductVariants pv_s ON pv_s.ProductColorId = pc_s.Id
              WHERE pc_s.ProductId = p.Id AND pv_s.SKU LIKE N'%' + @Search + N'%'
          )
      )
      AND (@MinPrice IS NULL OR dbo.fn_CalculateEffectivePrice(p.BasePrice, 0, p.DiscountPercentage, p.DiscountType, p.DiscountAmount, p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive) >= @MinPrice)
      AND (@MaxPrice IS NULL OR dbo.fn_CalculateEffectivePrice(p.BasePrice, 0, p.DiscountPercentage, p.DiscountType, p.DiscountAmount, p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive) <= @MaxPrice)
      AND EXISTS
      (
          SELECT 1
          FROM dbo.v_VisibleProductColors pc
          JOIN dbo.v_VisibleProductVariants pv ON pv.ProductColorId = pc.Id
          WHERE pc.ProductId = p.Id AND pv.IsActive = 1
            AND (@Colors IS NULL OR CHARINDEX(N',' + UPPER(dbo.fn_BaseColorFromHex(pc.ColorHex)) + N',', N',' + UPPER(@Colors) + N',') > 0)
            AND (@Sizes IS NULL OR CHARINDEX(N',' + UPPER(pv.Size) + N',', N',' + UPPER(@Sizes) + N',') > 0)
      )
    ORDER BY 
        CASE WHEN @SortBy = 'popular' THEN sales.UnitsSold END DESC,
        CASE WHEN @SortBy = 'popular' THEN review.Rating END DESC,
        CASE WHEN @SortBy = 'popular' THEN review.ReviewCount END DESC,
        CASE WHEN @SortBy = 'top_selling' THEN sales.UnitsSold END DESC,
        CASE WHEN @SortBy = 'price_asc' THEN dbo.fn_CalculateEffectivePrice(p.BasePrice, 0, p.DiscountPercentage, p.DiscountType, p.DiscountAmount, p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive) END ASC,
        CASE WHEN @SortBy = 'price_desc' THEN dbo.fn_CalculateEffectivePrice(p.BasePrice, 0, p.DiscountPercentage, p.DiscountType, p.DiscountAmount, p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive) END DESC,
        CASE WHEN @SortBy = 'newest' THEN p.CreatedAt END DESC,
        CASE WHEN @SortBy = 'rating' THEN review.Rating END DESC,
        p.Id DESC
    OFFSET (@PageNumber - 1) * @PageSize ROWS
    FETCH NEXT @PageSize ROWS ONLY;
END;

GO

-- Stored Procedure (78): sp_GetProductSpecifications
CREATE OR ALTER PROCEDURE dbo.sp_GetProductSpecifications
    @ProductId INT
AS
BEGIN
    SET NOCOUNT ON;

    SELECT d.SpecificationKey,
           d.DisplayName,
           v.SpecificationValue,
           ISNULL(cs.DisplayOrder, 99) AS DisplayOrder
    FROM dbo.Products p
    INNER JOIN dbo.ProductSpecificationValues v ON v.ProductId = p.Id
    INNER JOIN dbo.SpecificationDefinitions d ON d.Id = v.SpecificationId AND d.IsActive = 1
    LEFT JOIN dbo.CategorySpecifications cs ON cs.CategoryId = p.CategoryId AND cs.SpecificationId = d.Id
    WHERE p.Id = @ProductId
    ORDER BY ISNULL(cs.DisplayOrder, 99), d.DisplayName;
END;

GO

-- Stored Procedure (79): sp_GetRecentOrders
CREATE OR ALTER PROCEDURE dbo.sp_GetRecentOrders
    @Limit INT = 20,
    @Status NVARCHAR(50) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    SELECT TOP (@Limit)
        Id, OrderNumber, CustomerName, CustomerEmail, CustomerPhone,
        OrderSource, Status, Subtotal, DiscountAmount, TotalAmount, CreatedAt
    FROM dbo.Orders
    WHERE (@Status IS NULL OR Status = @Status)
    ORDER BY CreatedAt DESC;
END;

GO

-- Stored Procedure (80): sp_GetRelatedProducts
-- ----------------------------------------------------------------------------
-- 7. Update Procedure: dbo.sp_GetRelatedProducts
-- ----------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_GetRelatedProducts
    @ProductId INT
AS
BEGIN
    SET NOCOUNT ON;

    SELECT TOP (4)
        p.Id,
        p.Name,
        p.Slug,
        b.Name AS Brand,
        c.Name AS Category,
        p.BasePrice,
        p.DiscountPercentage,
        CAST(p.BasePrice * (1.0 - p.DiscountPercentage / 100.0) AS DECIMAL(18,2)) AS EffectivePrice,
        review.Rating,
        review.ReviewCount,
        p.MainImageUrl,
        p.Description,
        p.PublicationStatus
    FROM dbo.v_VisibleProducts sourceProduct
    INNER JOIN dbo.v_VisibleProducts p ON p.Id <> sourceProduct.Id AND p.IsActive = 1
    INNER JOIN dbo.Brands b ON b.Id = p.BrandId
    INNER JOIN dbo.Categories c ON c.Id = p.CategoryId
    OUTER APPLY (
        SELECT CAST(COALESCE(AVG(CAST(r.Rating AS DECIMAL(9,2))), 0) AS DECIMAL(3,2)) AS Rating,
               COUNT(*) AS ReviewCount
        FROM dbo.ProductReviews r
        WHERE r.ProductId = p.Id AND r.IsHidden = 0
    ) review
    WHERE sourceProduct.Id = @ProductId AND sourceProduct.IsActive = 1
      AND EXISTS (
          SELECT 1 FROM dbo.v_VisibleProductColors pc
          INNER JOIN dbo.v_VisibleProductVariants pv ON pv.ProductColorId = pc.Id
          WHERE pc.ProductId = p.Id AND pv.IsActive = 1
      )
    ORDER BY CASE
                 WHEN p.CategoryId = sourceProduct.CategoryId AND p.BrandId = sourceProduct.BrandId THEN 0
                 WHEN p.CategoryId = sourceProduct.CategoryId THEN 1
                 WHEN p.BrandId = sourceProduct.BrandId THEN 2
                 ELSE 3
             END,
             review.Rating DESC,
             review.ReviewCount DESC,
             p.CreatedAt DESC,
             p.Id ASC;
END;

GO

-- Stored Procedure (81): sp_GetShoppingState
CREATE OR ALTER PROCEDURE dbo.sp_GetShoppingState @UserId INT
AS
BEGIN
    SET NOCOUNT ON;
    -- One round trip returns current prices, visibility, stock, and reviews for both collections.
    SELECT (
        SELECT JSON_QUERY((
            SELECT ci.VariantId AS variantId, pc.ProductId AS productId,
                ci.Quantity AS quantity, ci.IsSelected AS isSelected,
                p.Name AS name, b.Name AS brand, v.Size AS size, pc.Color AS color,
                p.MainImageUrl AS imageUrl,
                dbo.fn_CalculateEffectivePrice(p.BasePrice, v.PriceAdjustment, p.DiscountPercentage,
                    p.DiscountType, p.DiscountAmount, p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive) AS price,
                CASE WHEN vp.Id IS NULL OR vv.Id IS NULL THEN 0
                     ELSE ISNULL(i.CurrentStock - i.ReservedStock, 0) END AS availableStock
            FROM dbo.CartItems ci
            JOIN dbo.ProductVariants v ON v.Id = ci.VariantId
            JOIN dbo.ProductColors pc ON pc.Id = v.ProductColorId
            JOIN dbo.Products p ON p.Id = pc.ProductId
            JOIN dbo.Brands b ON b.Id = p.BrandId
            LEFT JOIN dbo.v_VisibleProducts vp ON vp.Id = p.Id
            LEFT JOIN dbo.v_VisibleProductVariants vv ON vv.Id = v.Id
            LEFT JOIN dbo.Inventories i ON i.VariantId = v.Id
            WHERE ci.UserId = @UserId
            ORDER BY ci.Id
            FOR JSON PATH
        )) AS cart,
        JSON_QUERY((
            SELECT f.ProductId AS productId, p.Name AS name, b.Name AS brand, c.Name AS category,
                p.MainImageUrl AS imageUrl, p.BasePrice AS originalPrice,
                dbo.fn_CalculateEffectivePrice(p.BasePrice, 0, p.DiscountPercentage,
                    p.DiscountType, p.DiscountAmount, p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive) AS price,
                p.DiscountPercentage AS discountPercentage,
                review.Rating AS rating, review.ReviewCount AS reviewCount,
                CAST(CASE WHEN NOT EXISTS (
                    SELECT 1 FROM dbo.v_VisibleProductVariants v
                    JOIN dbo.ProductColors pc ON pc.Id = v.ProductColorId
                    JOIN dbo.Inventories i ON i.VariantId = v.Id
                    WHERE pc.ProductId = p.Id AND i.CurrentStock > i.ReservedStock
                ) THEN 1 ELSE 0 END AS BIT) AS isOutOfStock
            FROM dbo.Favorites f
            JOIN dbo.v_VisibleProducts p ON p.Id = f.ProductId
            JOIN dbo.Brands b ON b.Id = p.BrandId
            JOIN dbo.Categories c ON c.Id = p.CategoryId
            OUTER APPLY (
                SELECT CAST(ISNULL(AVG(CAST(r.Rating AS DECIMAL(9,2))), 0) AS DECIMAL(3,2)) AS Rating,
                    COUNT(*) AS ReviewCount
                FROM dbo.ProductReviews r WHERE r.ProductId = p.Id AND r.IsHidden = 0
            ) review
            WHERE f.UserId = @UserId
            ORDER BY f.Id
            FOR JSON PATH
        )) AS favorites
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
    ) AS ShoppingState;
END;

GO

-- Stored Procedure (82): sp_GetStorefrontStats
CREATE OR ALTER PROCEDURE dbo.sp_GetStorefrontStats
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @TotalBrands INT;
    DECLARE @TotalProducts INT;
    DECLARE @CompletedOrders INT;

    SELECT @TotalBrands = COUNT(*) FROM dbo.Brands;
    SELECT @TotalProducts = COUNT(*) FROM dbo.Products;
    SELECT @CompletedOrders = COUNT(*) FROM dbo.Orders WHERE Status = 'Completed';

    SELECT 
        @TotalBrands AS TotalBrands,
        @TotalProducts AS TotalProducts,
        @CompletedOrders AS CompletedOrders;
END;

GO

-- Stored Procedure (83): sp_GetTopCustomerReviews
CREATE OR ALTER PROCEDURE dbo.sp_GetTopCustomerReviews
    @Limit INT = 6
AS
BEGIN
    SET NOCOUNT ON;
    SELECT TOP (@Limit)
        r.Id,
        r.ProductId,
        r.ReviewerName,
        r.Rating,
        r.Title,
        r.Comment,
        r.IsVerifiedPurchase,
        r.CreatedAt,
        p.Name AS ProductName,
        p.Slug AS ProductSlug
    FROM dbo.ProductReviews r
    INNER JOIN dbo.Products p ON r.ProductId = p.Id
    WHERE r.IsHidden = 0
    ORDER BY r.Rating DESC, r.CreatedAt DESC, r.Id DESC;
END;

GO

-- Stored Procedure (84): sp_GetUserAddresses
CREATE OR ALTER PROCEDURE dbo.sp_GetUserAddresses
    @UserId INT
AS
BEGIN
    SET NOCOUNT ON;

    SELECT 
        a.Id,
        a.UserId,
        a.AddressLabel,
        ISNULL(NULLIF(LTRIM(RTRIM(a.RecipientName)), N''), CONCAT(u.FirstName, N' ', u.LastName)) AS RecipientName,
        ISNULL(NULLIF(LTRIM(RTRIM(a.PhoneNumber)), N''), u.PhoneNumber) AS PhoneNumber,
        a.StreetAddress,
        a.Barangay,
        a.City,
        a.Province,
        a.PostalCode,
        a.DeliveryLandmark,
        a.IsDefault,
        a.CreatedAt,
        a.UpdatedAt
    FROM dbo.UserAddresses a
    INNER JOIN dbo.Users u ON a.UserId = u.Id
    WHERE a.UserId = @UserId
    ORDER BY a.IsDefault DESC, a.Id DESC;
END;

GO

-- Stored Procedure (85): sp_GetUserByEmail
CREATE OR ALTER PROCEDURE dbo.sp_GetUserByEmail
    @Email NVARCHAR(256)
AS
BEGIN
    SET NOCOUNT ON;

    SELECT 
        u.Id,
        u.RoleId,
        r.Name AS RoleName,
        u.FirstName,
        u.LastName,
        CONCAT(u.FirstName, N' ', u.LastName) AS FullName,
        u.Email,
        u.PasswordHash,
        u.Salt,
        u.PhoneNumber,
        u.IsActive,
        u.CreatedAt
    FROM dbo.Users u
    INNER JOIN dbo.Roles r ON u.RoleId = r.Id
    WHERE u.Email = LOWER(LTRIM(RTRIM(@Email))) AND u.IsActive = 1;
END;

GO

-- Stored Procedure (86): sp_GetUserOrderDetails
-- 5. STORED PROCEDURE: sp_GetUserOrderDetails
-- =====================================================================================
CREATE OR ALTER PROCEDURE dbo.sp_GetUserOrderDetails
    @UserId INT,
    @OrderId INT = NULL,
    @OrderNumber NVARCHAR(50) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @UserId IS NULL
        THROW 52001, N'User identifier is required.', 1;

    DECLARE @ResolvedId INT;

    IF @OrderId IS NOT NULL
        SELECT @ResolvedId = Id FROM dbo.Orders WHERE Id = @OrderId AND UserId = @UserId;
    ELSE IF @OrderNumber IS NOT NULL
        SELECT @ResolvedId = Id FROM dbo.Orders WHERE OrderNumber = @OrderNumber AND UserId = @UserId;

    IF @ResolvedId IS NULL
        THROW 52002, N'Order not found or access denied.', 1;

    -- Result Set 1: Order Header
    SELECT
        o.Id,
        o.OrderNumber,
        o.UserId,
        o.CustomerName,
        o.CustomerEmail,
        o.CustomerPhone,
        o.OrderSource,
        o.Status,
        o.Subtotal,
        o.DiscountAmount,
        o.VoucherCode,
        o.CashTendered,
        o.ShippingFee,
        o.TotalAmount,
        o.ShippingMethod,
        o.ShippingRegion,
        o.ShippingAddress,
        o.ShippingBarangay,
        o.ShippingCity,
        o.ShippingProvince,
        o.ShippingPostalCode,
        o.Courier,
        o.TrackingNumber,
        o.DeliveryNotes,
        o.Notes,
        o.CreatedAt,
        o.UpdatedAt,
        ISNULL((SELECT TOP 1 p.PaymentGateway FROM dbo.Payments p WHERE p.OrderId = o.Id ORDER BY p.Id DESC), 'HitPay') AS PaymentMethod,
        ISNULL((SELECT TOP 1 p.Status FROM dbo.Payments p WHERE p.OrderId = o.Id ORDER BY p.Id DESC), 'Pending') AS PaymentStatus,
        (SELECT TOP 1 p.GatewayReference FROM dbo.Payments p WHERE p.OrderId = o.Id ORDER BY p.Id DESC) AS GatewayReference,
        (SELECT TOP 1 p.PaidAt FROM dbo.Payments p WHERE p.OrderId = o.Id ORDER BY p.Id DESC) AS PaidAt,
        (SELECT COUNT(*) FROM dbo.ReturnRequests rr WHERE rr.OrderId = o.Id) AS RmaCount,
        (SELECT TOP 1 rr.RequestType FROM dbo.ReturnRequests rr WHERE rr.OrderId = o.Id ORDER BY rr.Id DESC) AS LatestRmaType,
        (SELECT TOP 1 rr.Status FROM dbo.ReturnRequests rr WHERE rr.OrderId = o.Id ORDER BY rr.Id DESC) AS LatestRmaStatus,
        (SELECT TOP 1 rr.ResolutionType FROM dbo.ReturnRequests rr WHERE rr.OrderId = o.Id ORDER BY rr.Id DESC) AS LatestRmaResolution
    FROM dbo.Orders o
    WHERE o.Id = @ResolvedId;

    -- Result Set 2: Order Items
    SELECT
        oi.Id,
        oi.OrderId,
        oi.VariantId,
        c.ProductId AS ProductId,
        oi.Quantity,
        oi.UnitPrice,
        oi.TotalPrice,
        ISNULL(NULLIF(oi.ProductName, N''), p.Name) AS ProductName,
        p.Slug AS ProductSlug,
        p.MainImageUrl,
        ISNULL(NULLIF(oi.ColorName, N''), c.Color) AS Color,
        ISNULL(NULLIF(oi.Size, N''), v.Size) AS Size,
        ISNULL(NULLIF(oi.SKU, N''), v.SKU) AS SKU,
        (SELECT TOP 1 rr.Id FROM dbo.ReturnRequests rr WHERE rr.OrderItemId = oi.Id ORDER BY rr.Id DESC) AS RmaId,
        (SELECT TOP 1 rr.RmaNumber FROM dbo.ReturnRequests rr WHERE rr.OrderItemId = oi.Id ORDER BY rr.Id DESC) AS RmaNumber,
        (SELECT TOP 1 rr.RequestType FROM dbo.ReturnRequests rr WHERE rr.OrderItemId = oi.Id ORDER BY rr.Id DESC) AS RmaType,
        (SELECT TOP 1 rr.Status FROM dbo.ReturnRequests rr WHERE rr.OrderItemId = oi.Id ORDER BY rr.Id DESC) AS RmaStatus,
        (SELECT TOP 1 rr.ResolutionType FROM dbo.ReturnRequests rr WHERE rr.OrderItemId = oi.Id ORDER BY rr.Id DESC) AS RmaResolution,
        (SELECT TOP 1 pr.Id FROM dbo.ProductReviews pr WHERE pr.OrderId = oi.OrderId AND pr.ProductId = c.ProductId) AS ReviewId
    FROM dbo.OrderItems oi
    LEFT JOIN dbo.ProductVariants v ON oi.VariantId = v.Id
    LEFT JOIN dbo.ProductColors c ON v.ProductColorId = c.Id
    LEFT JOIN dbo.Products p ON c.ProductId = p.Id
    WHERE oi.OrderId = @ResolvedId;

    -- Result Set 3: Payments
    SELECT
        py.Id,
        py.OrderId,
        py.PaymentGateway,
        py.GatewayReference,
        py.Amount,
        py.Status,
        py.PaidAt,
        py.CreatedAt
    FROM dbo.Payments py
    WHERE py.OrderId = @ResolvedId ORDER BY py.Id DESC;
END;

GO

-- Stored Procedure (87): sp_GetUserOrders
-- 3. STORED PROCEDURE: sp_GetUserOrders
-- Updated: ItemCount uses SUM(oi.Quantity)
-- =====================================================================================
CREATE OR ALTER PROCEDURE dbo.sp_GetUserOrders
    @UserId INT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @UserEmail NVARCHAR(256);
    SELECT @UserEmail = Email FROM dbo.Users WHERE Id = @UserId;

    SELECT
        o.Id,
        o.OrderNumber,
        o.CustomerName,
        o.CustomerEmail,
        o.CustomerPhone,
        o.Subtotal,
        o.DiscountAmount,
        o.VoucherCode,
        o.ShippingFee,
        o.TotalAmount,
        o.Status AS OrderStatus,
        o.OrderSource,
        o.ShippingMethod,
        o.ShippingRegion,
        o.ShippingAddress,
        o.ShippingBarangay,
        o.ShippingCity,
        o.ShippingProvince,
        o.ShippingPostalCode,
        o.Courier,
        o.TrackingNumber,
        o.DeliveryNotes,
        o.Notes,
        o.CreatedAt,
        o.UpdatedAt,
        ISNULL((SELECT TOP 1 p.PaymentGateway FROM dbo.Payments p WHERE p.OrderId = o.Id ORDER BY p.Id DESC), 'HitPay') AS PaymentGateway,
        ISNULL((SELECT TOP 1 p.Status FROM dbo.Payments p WHERE p.OrderId = o.Id ORDER BY p.Id DESC), 'Pending') AS PaymentStatus,
        (SELECT TOP 1 p.GatewayReference FROM dbo.Payments p WHERE p.OrderId = o.Id ORDER BY p.Id DESC) AS GatewayReference,
        ISNULL((SELECT SUM(oi.Quantity) FROM dbo.OrderItems oi WHERE oi.OrderId = o.Id), 0) AS ItemCount,
        (SELECT COUNT(*) FROM dbo.ReturnRequests rr WHERE rr.OrderId = o.Id) AS RmaCount,
        (SELECT TOP 1 rr.RequestType FROM dbo.ReturnRequests rr WHERE rr.OrderId = o.Id ORDER BY rr.Id DESC) AS LatestRmaType,
        (SELECT TOP 1 rr.Status FROM dbo.ReturnRequests rr WHERE rr.OrderId = o.Id ORDER BY rr.Id DESC) AS LatestRmaStatus,
        (SELECT TOP 1 rr.ResolutionType FROM dbo.ReturnRequests rr WHERE rr.OrderId = o.Id ORDER BY rr.Id DESC) AS LatestRmaResolution,
        (SELECT STRING_AGG(p.MainImageUrl, ';')
         FROM (
             SELECT TOP 3 p.MainImageUrl
             FROM dbo.OrderItems oi
             JOIN dbo.ProductVariants pv ON oi.VariantId = pv.Id
             JOIN dbo.ProductColors pc ON pv.ProductColorId = pc.Id
             JOIN dbo.Products p ON pc.ProductId = p.Id
             WHERE oi.OrderId = o.Id
             ORDER BY oi.Id ASC
         ) p) AS PreviewImages,
        (SELECT 
            oi.Id AS Id,
            oi.Id AS OrderItemId,
            oi.OrderId,
            oi.VariantId,
            c.ProductId,
            oi.Quantity,
            oi.UnitPrice,
            oi.TotalPrice,
            ISNULL(NULLIF(oi.ProductName, N''), p.Name) AS ProductName,
            p.Slug AS ProductSlug,
            p.MainImageUrl,
            ISNULL(NULLIF(oi.ColorName, N''), c.Color) AS Color,
            ISNULL(NULLIF(oi.Size, N''), v.Size) AS Size,
            ISNULL(NULLIF(oi.SKU, N''), v.SKU) AS SKU,
            (SELECT TOP 1 rr.Id FROM dbo.ReturnRequests rr WHERE rr.OrderItemId = oi.Id ORDER BY rr.Id DESC) AS RmaId,
            (SELECT TOP 1 rr.RmaNumber FROM dbo.ReturnRequests rr WHERE rr.OrderItemId = oi.Id ORDER BY rr.Id DESC) AS RmaNumber,
            (SELECT TOP 1 rr.RequestType FROM dbo.ReturnRequests rr WHERE rr.OrderItemId = oi.Id ORDER BY rr.Id DESC) AS RmaType,
            (SELECT TOP 1 rr.Status FROM dbo.ReturnRequests rr WHERE rr.OrderItemId = oi.Id ORDER BY rr.Id DESC) AS RmaStatus,
            (SELECT TOP 1 rr.ResolutionType FROM dbo.ReturnRequests rr WHERE rr.OrderItemId = oi.Id ORDER BY rr.Id DESC) AS RmaResolution,
            (SELECT TOP 1 pr.Id FROM dbo.ProductReviews pr WHERE pr.OrderId = oi.OrderId AND pr.ProductId = c.ProductId) AS ReviewId
         FROM dbo.OrderItems oi
         LEFT JOIN dbo.ProductVariants v ON oi.VariantId = v.Id
         LEFT JOIN dbo.ProductColors c ON v.ProductColorId = c.Id
         LEFT JOIN dbo.Products p ON c.ProductId = p.Id
         WHERE oi.OrderId = o.Id
         FOR JSON PATH) AS ItemsJson
    FROM dbo.Orders o
    WHERE o.UserId = @UserId OR (o.UserId IS NULL AND o.CustomerEmail = @UserEmail)
    ORDER BY o.CreatedAt DESC;
END;

GO

-- Stored Procedure (88): sp_GetUserPayments
CREATE OR ALTER PROCEDURE dbo.sp_GetUserPayments
    @UserId INT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @UserEmail NVARCHAR(256);
    SELECT @UserEmail = Email FROM dbo.Users WHERE Id = @UserId;

    SELECT 
        py.Id AS PaymentId,
        py.OrderId,
        o.OrderNumber,
        py.PaymentGateway,
        py.GatewayReference,
        py.Amount,
        py.Status AS PaymentStatus,
        py.PaidAt,
        py.CreatedAt AS PaymentCreatedAt,
        o.CustomerName,
        o.CustomerEmail,
        o.ShippingMethod,
        o.TotalAmount AS OrderTotalAmount,
        (SELECT COUNT(*) FROM dbo.OrderItems oi WHERE oi.OrderId = o.Id) AS ItemCount
    FROM dbo.Payments py
    INNER JOIN dbo.Orders o ON py.OrderId = o.Id
    WHERE o.UserId = @UserId OR (o.UserId IS NULL AND o.CustomerEmail = @UserEmail)
    ORDER BY ISNULL(py.PaidAt, py.CreatedAt) DESC, py.Id DESC;
END;

GO

-- Stored Procedure (89): sp_GetUserProfile
CREATE OR ALTER PROCEDURE dbo.sp_GetUserProfile
    @UserId INT
AS
BEGIN
    SET NOCOUNT ON;

    SELECT 
        u.Id,
        u.RoleId,
        r.Name AS RoleName,
        u.FirstName,
        u.LastName,
        CONCAT(u.FirstName, N' ', u.LastName) AS FullName,
        u.Email,
        u.PhoneNumber,
        u.CreatedAt
    FROM dbo.Users u
    INNER JOIN dbo.Roles r ON u.RoleId = r.Id
    WHERE u.Id = @UserId AND u.IsActive = 1;
END;

GO

-- Stored Procedure (90): sp_GetVariantPriceInfo
CREATE OR ALTER PROCEDURE dbo.sp_GetVariantPriceInfo
    @VariantId INT
AS
BEGIN
    SET NOCOUNT ON;

    SELECT 
        pv.Id AS VariantId,
        pc.ProductId,
        p.Name AS ProductName,
        pv.SKU,
        pv.Size,
        pc.Color,
        CONVERT(DECIMAL(18,2), dbo.fn_CalculateEffectivePrice(p.BasePrice, pv.PriceAdjustment, p.DiscountPercentage, p.DiscountType, p.DiscountAmount, p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive)) AS UnitPrice
    FROM dbo.v_VisibleProductVariants pv
    INNER JOIN dbo.v_VisibleProductColors pc ON pv.ProductColorId = pc.Id
    INNER JOIN dbo.v_VisibleProducts p ON pc.ProductId = p.Id
    WHERE pv.Id = @VariantId AND pv.IsActive = 1 AND p.IsActive = 1;
END;

GO

-- Stored Procedure (91): sp_ImportShoppingState
-- Existing SQL rows win; import retries cannot add quantity twice.
CREATE OR ALTER PROCEDURE dbo.sp_ImportShoppingState
    @UserId INT, @Cart NVARCHAR(MAX), @Favorites NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRY
        BEGIN TRANSACTION;
        DECLARE @Owner INT;
        SELECT @Owner = Id FROM dbo.Users WITH (UPDLOCK, ROWLOCK) WHERE Id = @UserId AND IsActive = 1;
        IF @Owner IS NULL THROW 53048, 'Account is unavailable.', 1;
        INSERT dbo.CartItems(UserId, VariantId, Quantity, IsSelected)
        SELECT @UserId, saved.VariantId,
            CASE WHEN saved.Quantity > i.CurrentStock - i.ReservedStock THEN i.CurrentStock - i.ReservedStock ELSE saved.Quantity END,
            saved.IsSelected
        FROM (
            SELECT VariantId, MAX(Quantity) AS Quantity, CONVERT(BIT, MAX(CONVERT(INT, ISNULL(IsSelected, 1)))) AS IsSelected
            FROM OPENJSON(@Cart) WITH (VariantId INT, Quantity INT, IsSelected BIT)
            WHERE VariantId > 0 AND Quantity BETWEEN 1 AND 9999 GROUP BY VariantId
        ) saved
        JOIN dbo.v_VisibleProductVariants v ON v.Id = saved.VariantId
        JOIN dbo.Inventories i ON i.VariantId = v.Id AND i.CurrentStock > i.ReservedStock
        WHERE NOT EXISTS (SELECT 1 FROM dbo.CartItems WHERE UserId = @UserId AND VariantId = saved.VariantId);
        INSERT dbo.Favorites(UserId, ProductId)
        SELECT @UserId, p.Id FROM dbo.v_VisibleProducts p
        WHERE p.Id IN (SELECT TRY_CONVERT(INT, value) FROM OPENJSON(@Favorites))
            AND NOT EXISTS (SELECT 1 FROM dbo.Favorites WHERE UserId = @UserId AND ProductId = p.Id);
        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        THROW;
    END CATCH;
    EXEC dbo.sp_GetShoppingState @UserId;
END;

GO

-- Stored Procedure (92): sp_LogHitPayWebhook
CREATE OR ALTER PROCEDURE dbo.sp_LogHitPayWebhook
    @HitPayPaymentId NVARCHAR(100), @ReferenceNumber NVARCHAR(100), @RawPayload NVARCHAR(MAX),
    @SignatureReceived NVARCHAR(256), @IsSignatureValid BIT,
    @ProcessingStatus NVARCHAR(50), @ErrorMessage NVARCHAR(1000)
AS
BEGIN
    SET NOCOUNT ON;
    INSERT dbo.HitPayWebhookLogs (HitPayPaymentId, ReferenceNumber, RawPayload, SignatureReceived,
        IsSignatureValid, ProcessingStatus, ErrorMessage)
    VALUES (@HitPayPaymentId, @ReferenceNumber, @RawPayload, @SignatureReceived,
        @IsSignatureValid, @ProcessingStatus, @ErrorMessage);
END;

GO

-- Stored Procedure (93): sp_PreviewVoucher
-- 2. UPDATE STORED PROCEDURE: sp_PreviewVoucher (Enforce One-Time Use Per Customer)
CREATE OR ALTER PROCEDURE dbo.sp_PreviewVoucher
    @Code NVARCHAR(30), 
    @Items dbo.SaleLineInput READONLY,
    @CustomerEmail NVARCHAR(255) = NULL,
    @CustomerId INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM @Items) OR EXISTS (SELECT 1 FROM @Items WHERE Quantity <= 0) OR
       EXISTS (SELECT VariantId FROM @Items GROUP BY VariantId HAVING COUNT(*) > 1)
        THROW 54014, N'Choose valid, distinct merchandise items.', 1;

    DECLARE @Subtotal DECIMAL(18,2), @Count INT;
    SELECT @Subtotal = SUM(CONVERT(DECIMAL(18,2), dbo.fn_CalculateEffectivePrice(p.BasePrice, v.PriceAdjustment,
        p.DiscountPercentage, p.DiscountType, p.DiscountAmount, p.DiscountStartDate, p.DiscountEndDate, p.DiscountIsActive)) * l.Quantity),
        @Count = COUNT(*)
    FROM @Items l JOIN dbo.v_VisibleProductVariants v ON v.Id = l.VariantId
    JOIN dbo.v_VisibleProductColors c ON c.Id = v.ProductColorId
    JOIN dbo.v_VisibleProducts p ON p.Id = c.ProductId;

    IF @Count <> (SELECT COUNT(*) FROM @Items) THROW 54014, N'An item is no longer available.', 1;

    DECLARE @Id INT, @Discount DECIMAL(18,2), @Type NVARCHAR(20);
    EXEC dbo.sp_CalculateVoucher @Code, @Subtotal, 0, @Id OUTPUT, @Discount OUTPUT, @Type OUTPUT;

    -- Check if this customer has already used this voucher
    IF (@CustomerId IS NOT NULL OR (@CustomerEmail IS NOT NULL AND LEN(LTRIM(RTRIM(@CustomerEmail))) > 0))
    BEGIN
        IF EXISTS (
            SELECT 1 
            FROM dbo.VoucherRedemptions vr
            JOIN dbo.Orders o ON vr.OrderId = o.Id
            WHERE vr.VoucherId = @Id 
              AND vr.ReleasedAt IS NULL
              AND o.Status <> N'Cancelled'
              AND (
                  (@CustomerId IS NOT NULL AND o.UserId = @CustomerId)
                  OR (@CustomerEmail IS NOT NULL AND LEN(LTRIM(RTRIM(@CustomerEmail))) > 0 
                      AND LOWER(LTRIM(RTRIM(o.CustomerEmail))) = LOWER(LTRIM(RTRIM(@CustomerEmail))))
              )
        )
        BEGIN
            THROW 54017, N'You have already used this voucher code. Vouchers are limited to one use per customer.', 1;
        END
    END

    SELECT 
        UPPER(LTRIM(RTRIM(@Code))) AS Code, 
        @Subtotal AS Subtotal,
        @Discount AS DiscountAmount, 
        @Subtotal - @Discount AS DiscountedSubtotal,
        @Type AS DiscountType;
END;

GO

-- Stored Procedure (94): sp_RecordPayment
CREATE OR ALTER PROCEDURE dbo.sp_RecordPayment
    @OrderId INT,
    @PaymentGateway NVARCHAR(50),
    @GatewayReference NVARCHAR(100) = NULL,
    @Amount DECIMAL(18,2),
    @Status NVARCHAR(50) = 'Pending',
    @PaidAt DATETIME2 = NULL,
    @PaymentId INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        BEGIN TRANSACTION;
        SET @PaymentId = NULL;

        IF @GatewayReference IS NOT NULL
        BEGIN
            SELECT @PaymentId = Id
            FROM dbo.Payments WITH (UPDLOCK, HOLDLOCK)
            WHERE PaymentGateway = @PaymentGateway AND GatewayReference = @GatewayReference;

            IF @PaymentId IS NOT NULL
            BEGIN
                IF EXISTS (SELECT 1 FROM dbo.Payments WHERE Id = @PaymentId AND (OrderId <> @OrderId OR Amount <> @Amount))
                    THROW 51016, N'Gateway reference belongs to another payment.', 1;
                COMMIT TRANSACTION;
                RETURN;
            END;
        END;

        INSERT INTO dbo.Payments (
            OrderId, PaymentGateway, GatewayReference, Amount, Status, PaidAt, CreatedAt
        ) VALUES (
            @OrderId, @PaymentGateway, @GatewayReference, @Amount, @Status, @PaidAt, SYSUTCDATETIME()
        );

        SET @PaymentId = SCOPE_IDENTITY();
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;

GO

-- Stored Procedure (95): sp_RecordPaymentFailure
CREATE OR ALTER PROCEDURE dbo.sp_RecordPaymentFailure
    @OrderNumber NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;

    UPDATE p
    SET p.Status = N'Failed'
    FROM dbo.Payments p
    JOIN dbo.Orders o ON o.Id = p.OrderId
    WHERE o.OrderNumber = @OrderNumber;
END;

GO

-- Stored Procedure (96): sp_RefreshOrderStockAlerts
CREATE OR ALTER PROCEDURE dbo.sp_RefreshOrderStockAlerts @OrderId INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRANSACTION;
    UPDATE a SET IsDismissed = 1, DismissedAt = SYSUTCDATETIME()
    FROM dbo.RestockAlerts a JOIN dbo.Inventories i ON i.Id = a.InventoryId
    WHERE a.IsDismissed = 0 AND i.IsLowStock = 0
      AND EXISTS (SELECT 1 FROM dbo.OrderItems oi WHERE oi.OrderId = @OrderId AND oi.VariantId = i.VariantId);
    INSERT dbo.RestockAlerts(InventoryId, Severity)
    SELECT i.Id, CASE WHEN i.CurrentStock - i.ReservedStock = 0 THEN N'CRITICAL_ZERO' ELSE N'LOW_STOCK' END
    FROM dbo.Inventories i WITH (UPDLOCK, ROWLOCK)
    WHERE i.IsLowStock = 1
      AND EXISTS (SELECT 1 FROM dbo.OrderItems oi WHERE oi.OrderId = @OrderId AND oi.VariantId = i.VariantId)
      AND NOT EXISTS (SELECT 1 FROM dbo.RestockAlerts a WITH (UPDLOCK, HOLDLOCK) WHERE a.InventoryId = i.Id AND a.IsDismissed = 0);
    COMMIT TRANSACTION;
END;

GO

-- Stored Procedure (97): sp_RegisterUser
CREATE OR ALTER PROCEDURE dbo.sp_RegisterUser
    @FirstName     NVARCHAR(100),
    @LastName      NVARCHAR(100),
    @Email         NVARCHAR(256),
    @PasswordHash  NVARCHAR(512),
    @Salt          NVARCHAR(128),
    @PhoneNumber   NVARCHAR(30),
    @RoleName      NVARCHAR(50) = N'Customer',
    @NewUserId     INT OUTPUT,
    @Success       BIT OUTPUT,
    @ErrorMessage  NVARCHAR(500) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        BEGIN TRANSACTION;

        SET @FirstName = LTRIM(RTRIM(@FirstName));
        SET @LastName  = LTRIM(RTRIM(@LastName));
        SET @Email     = LOWER(LTRIM(RTRIM(@Email)));
        SET @PhoneNumber = LTRIM(RTRIM(@PhoneNumber));

        -- 1. Input Validations
        IF @FirstName IS NULL OR LEN(@FirstName) = 0
        BEGIN
            SET @Success = 0;
            SET @ErrorMessage = N'First name is required.';
            ROLLBACK TRANSACTION;
            RETURN;
        END;

        IF @LastName IS NULL OR LEN(@LastName) = 0
        BEGIN
            SET @Success = 0;
            SET @ErrorMessage = N'Last name is required.';
            ROLLBACK TRANSACTION;
            RETURN;
        END;

        IF @Email IS NULL OR LEN(@Email) = 0
        BEGIN
            SET @Success = 0;
            SET @ErrorMessage = N'Email address is required.';
            ROLLBACK TRANSACTION;
            RETURN;
        END;

        IF @PhoneNumber IS NULL OR LEN(@PhoneNumber) = 0
        BEGIN
            SET @Success = 0;
            SET @ErrorMessage = N'Mobile phone number is required.';
            ROLLBACK TRANSACTION;
            RETURN;
        END;

        -- 2. Duplicate Email Check
        IF EXISTS (SELECT 1 FROM dbo.Users WHERE Email = @Email)
        BEGIN
            SET @Success = 0;
            SET @ErrorMessage = N'An account with this email address already exists.';
            ROLLBACK TRANSACTION;
            RETURN;
        END;

        -- 3. Duplicate Phone Number Check
        IF EXISTS (SELECT 1 FROM dbo.Users WHERE PhoneNumber = @PhoneNumber)
        BEGIN
            SET @Success = 0;
            SET @ErrorMessage = N'An account with this mobile phone number already exists.';
            ROLLBACK TRANSACTION;
            RETURN;
        END;

        -- 4. Role lookup
        DECLARE @RoleId INT;
        SELECT @RoleId = Id FROM dbo.Roles WHERE Name = @RoleName;

        IF @RoleId IS NULL
        BEGIN
            SET @Success = 0;
            SET @ErrorMessage = CONCAT(N'Specified role "', @RoleName, N'" was not found.');
            ROLLBACK TRANSACTION;
            RETURN;
        END;

        -- 5. Insert normalized user record (without redundant FullName)
        INSERT INTO dbo.Users (
            RoleId, FirstName, LastName, Email, PasswordHash, Salt, PhoneNumber, IsActive, CreatedAt
        ) VALUES (
            @RoleId, @FirstName, @LastName, @Email, @PasswordHash, @Salt, @PhoneNumber, 1, SYSUTCDATETIME()
        );

        SET @NewUserId = SCOPE_IDENTITY();
        SET @Success = 1;
        SET @ErrorMessage = NULL;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        SET @Success = 0;
        SET @ErrorMessage = ERROR_MESSAGE();
    END CATCH
END;

GO

-- Stored Procedure (98): sp_ReportReview
-- 2. STORED PROCEDURE: sp_ReportReview
-- Prevents users from reporting their own reviews
-- =====================================================================================
CREATE OR ALTER PROCEDURE dbo.sp_ReportReview
    @ReviewId INT,
    @UserId INT = NULL,
    @IpAddress NVARCHAR(45) = NULL,
    @Reason NVARCHAR(50), -- 'SPAM', 'OFFENSIVE', 'IRRELEVANT', 'FAKE'
    @Notes NVARCHAR(255) = NULL,
    @Success BIT OUTPUT,
    @ErrorMessage NVARCHAR(255) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @ReviewAuthorId INT;

        SELECT @ReviewAuthorId = UserId
        FROM dbo.ProductReviews WITH (UPDLOCK, ROWLOCK)
        WHERE Id = @ReviewId;

        IF @ReviewAuthorId IS NULL AND NOT EXISTS (SELECT 1 FROM dbo.ProductReviews WHERE Id = @ReviewId)
        BEGIN
            SET @Success = 0;
            SET @ErrorMessage = N'Review not found.';
            ROLLBACK TRANSACTION;
            RETURN;
        END

        -- Disallow reporting own reviews
        IF @UserId IS NOT NULL AND @ReviewAuthorId IS NOT NULL AND @UserId = @ReviewAuthorId
        BEGIN
            SET @Success = 0;
            SET @ErrorMessage = N'You cannot report your own review.';
            ROLLBACK TRANSACTION;
            RETURN;
        END

        -- Check duplicate report by user
        IF @UserId IS NOT NULL AND EXISTS (SELECT 1 FROM dbo.ReviewReports WHERE ReviewId = @ReviewId AND UserId = @UserId)
        BEGIN
            SET @Success = 0;
            SET @ErrorMessage = N'You have already reported this review.';
            ROLLBACK TRANSACTION;
            RETURN;
        END
        -- Check duplicate report by IP if guest
        ELSE IF @UserId IS NULL AND @IpAddress IS NOT NULL AND EXISTS (SELECT 1 FROM dbo.ReviewReports WHERE ReviewId = @ReviewId AND IpAddress = @IpAddress)
        BEGIN
            SET @Success = 0;
            SET @ErrorMessage = N'You have already reported this review.';
            ROLLBACK TRANSACTION;
            RETURN;
        END

        INSERT INTO dbo.ReviewReports (ReviewId, UserId, IpAddress, Reason, Notes)
        VALUES (@ReviewId, @UserId, @IpAddress, @Reason, @Notes);

        -- Auto-hide after three stored reports.
        UPDATE dbo.ProductReviews
        SET 
            IsHidden = CASE WHEN (SELECT COUNT(*) FROM dbo.ReviewReports WHERE ReviewId = @ReviewId) >= 3 THEN 1 ELSE IsHidden END
        WHERE Id = @ReviewId;

        COMMIT TRANSACTION;

        SET @Success = 1;
        SET @ErrorMessage = NULL;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        SET @Success = 0;
        SET @ErrorMessage = ERROR_MESSAGE();
    END CATCH
END;

GO

-- Stored Procedure (99): sp_ReserveStockAtomic
CREATE OR ALTER PROCEDURE dbo.sp_ReserveStockAtomic
    @VariantId INT,
    @Quantity INT,
    @OrderNumber NVARCHAR(50),
    @Success BIT OUTPUT,
    @ErrorMessage NVARCHAR(255) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @CurrentStock INT, @ReservedStock INT;

    SELECT @CurrentStock = CurrentStock, @ReservedStock = ReservedStock
    FROM dbo.Inventories WITH (UPDLOCK, ROWLOCK)
    WHERE VariantId = @VariantId;

    IF @CurrentStock IS NULL
    BEGIN
        SET @Success = 0;
        SET @ErrorMessage = N'Inventory record not found for variant.';
        RETURN;
    END;

    IF @CurrentStock - @ReservedStock < @Quantity
    BEGIN
        SET @Success = 0;
        SET @ErrorMessage = CONCAT(N'Insufficient available stock. Available: ', @CurrentStock - @ReservedStock, N', Requested: ', @Quantity);
        RETURN;
    END;

    UPDATE dbo.Inventories
    SET ReservedStock = ReservedStock + @Quantity,
        UpdatedAt = SYSUTCDATETIME()
    WHERE VariantId = @VariantId;

    SET @Success = 1;
    SET @ErrorMessage = NULL;
END;

GO

-- Stored Procedure (100): sp_RestockInventory
CREATE OR ALTER PROCEDURE dbo.sp_RestockInventory
    @VariantId INT,
    @RestockQuantity INT,
    @UserId INT,
    @SupplierInvoice NVARCHAR(100),
    @Notes NVARCHAR(500),
    @NewStock INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @RestockQuantity IS NULL OR @RestockQuantity <= 0
        THROW 51011, N'Restock quantity must be greater than zero.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @OldStock INT, @ReservedStock INT;

        SELECT @OldStock = CurrentStock, @ReservedStock = ReservedStock
        FROM dbo.Inventories WITH (UPDLOCK, ROWLOCK)
        WHERE VariantId = @VariantId;

        IF @OldStock IS NULL
        BEGIN
            RAISERROR('Variant inventory not found.', 16, 1);
            ROLLBACK TRANSACTION;
            RETURN;
        END

        UPDATE dbo.Inventories
        SET CurrentStock = CurrentStock + @RestockQuantity,
            LastRestockedAt = SYSUTCDATETIME(),
            UpdatedAt = SYSUTCDATETIME()
        WHERE VariantId = @VariantId;

        SET @NewStock = @OldStock + @RestockQuantity;

        INSERT INTO dbo.StockAuditLogs (
            VariantId, UserId, ChangeType, PreviousStock, QuantityChanged, ReferenceNumber, Notes
        ) VALUES (
            @VariantId, @UserId, N'RESTOCK', @OldStock, @RestockQuantity, @SupplierInvoice, @Notes
        );

        -- Dismiss open alerts for this inventory if stock is now healthy
        DECLARE @InvId INT, @ReorderPoint INT;
        SELECT @InvId = Id, @ReorderPoint = ReorderPoint FROM dbo.Inventories WHERE VariantId = @VariantId;

        IF @NewStock - @ReservedStock > @ReorderPoint
        BEGIN
            UPDATE dbo.RestockAlerts
            SET IsDismissed = 1, DismissedAt = SYSUTCDATETIME()
            WHERE InventoryId = @InvId AND IsDismissed = 0;
        END

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;

GO

-- Stored Procedure (101): sp_SaveUserAddress
-- ----------------------------------------------------------------------------
-- 6. Procedure: dbo.sp_SaveUserAddress (Transactional)
-- ----------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE dbo.sp_SaveUserAddress
    @Id INT = NULL,
    @UserId INT,
    @AddressLabel NVARCHAR(50) = NULL,
    @RecipientName NVARCHAR(100) = NULL,
    @PhoneNumber NVARCHAR(30) = NULL,
    @StreetAddress NVARCHAR(255),
    @Barangay NVARCHAR(100) = NULL,
    @City NVARCHAR(100),
    @Province NVARCHAR(100),
    @PostalCode NVARCHAR(20) = NULL,
    @DeliveryLandmark NVARCHAR(255) = NULL,
    @IsDefault BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @UserId IS NULL OR NOT EXISTS (SELECT 1 FROM dbo.Users WHERE Id = @UserId)
        THROW 53011, N'User not found.', 1;

    IF @RecipientName IS NULL OR LEN(LTRIM(RTRIM(@RecipientName))) = 0
    BEGIN
        SELECT @RecipientName = LTRIM(RTRIM(CONCAT(FirstName, N' ', LastName)))
        FROM dbo.Users
        WHERE Id = @UserId;
    END

    IF @PhoneNumber IS NULL OR LEN(LTRIM(RTRIM(@PhoneNumber))) = 0
    BEGIN
        SELECT @PhoneNumber = PhoneNumber
        FROM dbo.Users
        WHERE Id = @UserId;
    END

    IF @StreetAddress IS NULL OR LEN(LTRIM(RTRIM(@StreetAddress))) = 0
        THROW 53013, N'Street address is required.', 1;

    IF @City IS NULL OR LEN(LTRIM(RTRIM(@City))) = 0
        THROW 53015, N'City / Municipality is required.', 1;

    IF @Province IS NULL OR LEN(LTRIM(RTRIM(@Province))) = 0
        THROW 53016, N'Province is required.', 1;

    SET @AddressLabel = ISNULL(NULLIF(LTRIM(RTRIM(@AddressLabel)), N''), N'Home');
    SET @RecipientName = ISNULL(NULLIF(LTRIM(RTRIM(@RecipientName)), N''), N'Account Holder');
    SET @PhoneNumber = ISNULL(NULLIF(LTRIM(RTRIM(@PhoneNumber)), N''), N'');
    SET @Barangay = ISNULL(NULLIF(LTRIM(RTRIM(@Barangay)), N''), N'');
    SET @PostalCode = ISNULL(NULLIF(LTRIM(RTRIM(@PostalCode)), N''), N'');

    BEGIN TRANSACTION;

    IF NOT EXISTS (SELECT 1 FROM dbo.UserAddresses WHERE UserId = @UserId)
    BEGIN
        SET @IsDefault = 1;
    END

    IF @IsDefault = 1
    BEGIN
        UPDATE dbo.UserAddresses
        SET IsDefault = 0,
            UpdatedAt = SYSUTCDATETIME()
        WHERE UserId = @UserId;
    END

    DECLARE @TargetId INT = @Id;

    IF @TargetId IS NOT NULL AND @TargetId > 0 AND EXISTS (SELECT 1 FROM dbo.UserAddresses WHERE Id = @TargetId AND UserId = @UserId)
    BEGIN
        UPDATE dbo.UserAddresses
        SET AddressLabel = @AddressLabel,
            RecipientName = @RecipientName,
            PhoneNumber = @PhoneNumber,
            StreetAddress = LTRIM(RTRIM(@StreetAddress)),
            Barangay = @Barangay,
            City = LTRIM(RTRIM(@City)),
            Province = LTRIM(RTRIM(@Province)),
            PostalCode = @PostalCode,
            DeliveryLandmark = NULLIF(LTRIM(RTRIM(@DeliveryLandmark)), N''),
            IsDefault = @IsDefault,
            UpdatedAt = SYSUTCDATETIME()
        WHERE Id = @TargetId AND UserId = @UserId;
    END
    ELSE
    BEGIN
        INSERT INTO dbo.UserAddresses (
            UserId, AddressLabel, RecipientName, PhoneNumber,
            StreetAddress, Barangay, City, Province, PostalCode,
            DeliveryLandmark, IsDefault, CreatedAt, UpdatedAt
        )
        VALUES (
            @UserId, @AddressLabel, @RecipientName, @PhoneNumber,
            LTRIM(RTRIM(@StreetAddress)), @Barangay,
            LTRIM(RTRIM(@City)), LTRIM(RTRIM(@Province)), @PostalCode,
            NULLIF(LTRIM(RTRIM(@DeliveryLandmark)), N''), @IsDefault,
            SYSUTCDATETIME(), SYSUTCDATETIME()
        );

        SET @TargetId = CONVERT(INT, SCOPE_IDENTITY());
    END

    COMMIT TRANSACTION;

    SELECT 
        a.Id,
        a.UserId,
        a.AddressLabel,
        a.RecipientName,
        a.PhoneNumber,
        a.StreetAddress,
        a.Barangay,
        a.City,
        a.Province,
        a.PostalCode,
        a.DeliveryLandmark,
        a.IsDefault,
        a.CreatedAt,
        a.UpdatedAt
    FROM dbo.UserAddresses a
    WHERE a.Id = @TargetId;
END;

GO

-- Stored Procedure (102): sp_UpdateUserProfile
CREATE OR ALTER PROCEDURE dbo.sp_UpdateUserProfile @UserId INT, @FirstName NVARCHAR(100), @LastName NVARCHAR(100), @PhoneNumber NVARCHAR(30) = NULL AS BEGIN SET NOCOUNT ON; SET ANSI_NULLS ON; SET QUOTED_IDENTIFIER ON; IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE Id = @UserId AND IsActive = 1) THROW 53001, N'User account not found or inactive.', 1; IF @FirstName IS NULL OR LEN(LTRIM(RTRIM(@FirstName))) = 0 THROW 53002, N'First name is required.', 1; IF @LastName IS NULL OR LEN(LTRIM(RTRIM(@LastName))) = 0 THROW 53003, N'Last name is required.', 1; IF @PhoneNumber IS NOT NULL AND LEN(LTRIM(RTRIM(@PhoneNumber))) > 0 BEGIN SET @PhoneNumber = LTRIM(RTRIM(@PhoneNumber)); IF EXISTS (SELECT 1 FROM dbo.Users WHERE PhoneNumber = @PhoneNumber AND Id <> @UserId) THROW 53005, N'This mobile phone number is already registered to another account.', 1; END ELSE BEGIN SELECT @PhoneNumber = PhoneNumber FROM dbo.Users WHERE Id = @UserId; END; UPDATE dbo.Users SET FirstName = LTRIM(RTRIM(@FirstName)), LastName = LTRIM(RTRIM(@LastName)), PhoneNumber = @PhoneNumber, UpdatedAt = SYSUTCDATETIME() WHERE Id = @UserId; SELECT u.Id, r.Name AS RoleName, u.FirstName, u.LastName, CONCAT(u.FirstName, N' ', u.LastName) AS FullName, u.Email, u.PhoneNumber, u.CreatedAt FROM dbo.Users u INNER JOIN dbo.Roles r ON u.RoleId = r.Id WHERE u.Id = @UserId; END;

GO

-- Stored Procedure (103): sp_UpsertProductSpecificationValue
CREATE OR ALTER PROCEDURE dbo.sp_UpsertProductSpecificationValue
    @ProductId INT,
    @SpecificationKey NVARCHAR(80),
    @SpecificationValue NVARCHAR(1000)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @SpecificationId INT;
    SELECT @SpecificationId = d.Id
    FROM dbo.SpecificationDefinitions d
    INNER JOIN dbo.Products p ON p.Id = @ProductId AND p.IsActive = 1
    INNER JOIN dbo.CategorySpecifications cs ON cs.CategoryId = p.CategoryId AND cs.SpecificationId = d.Id
    WHERE d.SpecificationKey = @SpecificationKey AND d.IsActive = 1;

    IF @SpecificationId IS NULL
        THROW 50012, 'Specification is not configured for this product category.', 1;
    IF NULLIF(LTRIM(RTRIM(@SpecificationValue)), N'') IS NULL
        THROW 50013, 'Specification value is required.', 1;

    BEGIN TRANSACTION;
    UPDATE dbo.ProductSpecificationValues WITH (UPDLOCK, SERIALIZABLE)
       SET SpecificationValue = LTRIM(RTRIM(@SpecificationValue)),
           UpdatedAt = SYSUTCDATETIME()
     WHERE ProductId = @ProductId AND SpecificationId = @SpecificationId;

    IF @@ROWCOUNT = 0
        INSERT dbo.ProductSpecificationValues (ProductId, SpecificationId, SpecificationValue)
        VALUES (@ProductId, @SpecificationId, LTRIM(RTRIM(@SpecificationValue)));
    COMMIT TRANSACTION;
END;

GO

-- Stored Procedure (104): sp_ValidateOrderTotals
CREATE OR ALTER PROCEDURE dbo.sp_ValidateOrderTotals
    @OrderId INT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @Subtotal DECIMAL(18,2), @LineTotal DECIMAL(18,2), @LineCount INT;
    SELECT @Subtotal = Subtotal FROM dbo.Orders WITH (UPDLOCK, ROWLOCK) WHERE Id = @OrderId;
    SELECT @LineTotal = SUM(TotalPrice), @LineCount = COUNT(*)
    FROM dbo.OrderItems WHERE OrderId = @OrderId;

    IF @Subtotal IS NULL OR @LineCount = 0 OR @LineTotal <> @Subtotal
        THROW 51017, N'Order subtotal does not match its items.', 1;
END;

GO

-- Stored Procedure (105): sp_AdminDeleteReview
CREATE OR ALTER PROCEDURE dbo.sp_AdminDeleteReview
    @ReviewId INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRANSACTION;

    IF NOT EXISTS (SELECT 1 FROM dbo.ProductReviews WHERE Id = @ReviewId)
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 52008, N'Review not found.', 1;
    END;

    -- Explicitly remove community report logs first
    DELETE FROM dbo.ReviewReports WHERE ReviewId = @ReviewId;

    -- Permanently delete the review
    DELETE FROM dbo.ProductReviews WHERE Id = @ReviewId;

    COMMIT TRANSACTION;

    SELECT @ReviewId AS DeletedReviewId;
END;
GO

PRINT N'====================================================================================';
PRINT N'HelmetCartelDB setup script completed successfully!';
PRINT N'Schema, stored procedures, and lookup data are ready.';
PRINT N'====================================================================================';
GO
